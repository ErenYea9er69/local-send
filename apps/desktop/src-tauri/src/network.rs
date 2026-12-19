use axum::{
    extract::{DefaultBodyLimit, Multipart, State as AxumState},
    http::{HeaderMap, StatusCode},
    routing::{get, post},
    Json, Router,
};
use serde::{Deserialize, Serialize};
use sha2::{Digest, Sha256};
use std::{
    net::{Ipv4Addr, SocketAddr},
    path::{Path, PathBuf},
    time::Duration,
};
use tauri::{AppHandle, Emitter};
use tokio::{
    fs::OpenOptions,
    io::AsyncWriteExt,
    net::{TcpListener, UdpSocket},
    time::interval,
};
use crate::{AppState, SharedState, API_PORT, DISCOVERY_PORT};

const MULTICAST_GROUP: Ipv4Addr = Ipv4Addr::new(239, 255, 43, 21);

#[derive(Clone, Serialize, Deserialize)]
struct DeviceBeacon {
    protocol: String,
    version: u8,
    id: String,
    name: String,
    platform: String,
    address: String,
    port: u16,
}

#[derive(Deserialize)]
struct PairRequest {
    code: String,
    device_id: String,
    device_name: String,
    platform: String,
}

#[derive(Serialize)]
struct PairResponse {
    token: String,
    expires_in_seconds: u64,
}

#[derive(Serialize)]
struct HealthResponse {
    ok: bool,
    receiving_enabled: bool,
    protocol_version: u8,
}

#[derive(Serialize)]
struct SavedFile {
    name: String,
    bytes: u64,
    sha256: String,
}

#[derive(Serialize)]
struct UploadResponse {
    files: Vec<SavedFile>,
}

pub async fn start_services(
    app: AppHandle,
    state: SharedState,
) -> Result<(), Box<dyn std::error::Error + Send + Sync>> {
    let api_state = state.clone();
    let router = Router::new()
        .route("/api/v1/health", get(health))
        .route("/api/v1/pair", post(pair))
        .route("/api/v1/files", post(receive_files))
        .layer(DefaultBodyLimit::disable())
        .with_state(api_state);

    let listener = TcpListener::bind(SocketAddr::from(([0, 0, 0, 0], API_PORT))).await?;
    tokio::spawn(async move {
        if let Err(error) = axum::serve(listener, router).await {
            eprintln!("LanBridge HTTP server stopped: {error}");
        }
    });

    let socket = UdpSocket::bind(SocketAddr::from(([0, 0, 0, 0], DISCOVERY_PORT))).await?;
    socket.join_multicast_v4(MULTICAST_GROUP, Ipv4Addr::UNSPECIFIED)?;
    let mut ticker = interval(Duration::from_secs(3));
    let mut buffer = [0_u8; 2048];

    loop {
        tokio::select! {
            _ = ticker.tick() => {
                let address = local_ip_address::local_ip()
                    .map(|ip| ip.to_string())
                    .unwrap_or_else(|_| "127.0.0.1".to_string());
                let beacon = DeviceBeacon {
                    protocol: "lanbridge".to_string(),
                    version: 1,
                    id: state.id.clone(),
                    name: state.name.clone(),
                    platform: "windows".to_string(),
                    address,
                    port: API_PORT,
                };
                if let Ok(payload) = serde_json::to_vec(&beacon) {
                    let _ = socket.send_to(&payload, SocketAddr::from((MULTICAST_GROUP, DISCOVERY_PORT))).await;
                }
            }
            received = socket.recv_from(&mut buffer) => {
                if let Ok((length, _peer)) = received {
                    if let Ok(beacon) = serde_json::from_slice::<DeviceBeacon>(&buffer[..length]) {
                        if beacon.protocol == "lanbridge" && beacon.version == 1 && beacon.id != state.id {
                            let _ = app.emit("device-found", beacon);
                        }
                    }
                }
            }
        }
    }
}

async fn health(AxumState(state): AxumState<SharedState>) -> Json<HealthResponse> {
    Json(HealthResponse {
        ok: true,
        receiving_enabled: state.accept_files.load(std::sync::atomic::Ordering::Relaxed),
        protocol_version: 1,
    })
}

async fn pair(
    AxumState(state): AxumState<SharedState>,
    Json(request): Json<PairRequest>,
) -> Result<Json<PairResponse>, StatusCode> {
    if std::time::Instant::now() > state.pairing_expires_at {
        return Err(StatusCode::UNAUTHORIZED);
    }
    if request.code.trim().to_uppercase() != state.pairing_code {
        return Err(StatusCode::UNAUTHORIZED);
    }
    if request.device_id.trim().is_empty() || request.device_name.trim().is_empty() {
        return Err(StatusCode::BAD_REQUEST);
    }
    let token = uuid::Uuid::new_v4().to_string();
    state.paired_devices.lock().await.insert(request.device_id, token.clone());
    let _device_label = (request.device_name, request.platform);
    Ok(Json(PairResponse { token, expires_in_seconds: 86_400 }))
}

async fn receive_files(
    AxumState(state): AxumState<SharedState>,
    headers: HeaderMap,
    mut multipart: Multipart,
) -> Result<Json<UploadResponse>, StatusCode> {
    if !state.accept_files.load(std::sync::atomic::Ordering::Relaxed) {
        return Err(StatusCode::FORBIDDEN);
    }
    let bearer = headers
        .get(axum::http::header::AUTHORIZATION)
        .and_then(|value| value.to_str().ok())
        .and_then(|value| value.strip_prefix("Bearer "))
        .ok_or(StatusCode::UNAUTHORIZED)?;
    let authorized = state.paired_devices.lock().await.values().any(|token| token == bearer);
    if !authorized {
        return Err(StatusCode::UNAUTHORIZED);
    }

    let mut saved = Vec::new();
    while let Some(mut field) = multipart.next_field().await.map_err(|_| StatusCode::BAD_REQUEST)? {
        let raw_name = field.file_name().unwrap_or("received-file.bin").to_string();
        let safe_name = sanitize_filename(&raw_name);
        let destination = unique_destination(&state.download_dir, &safe_name);
        let mut output = OpenOptions::new()
            .write(true)
            .create_new(true)
            .open(&destination)
            .await
            .map_err(|_| StatusCode::INTERNAL_SERVER_ERROR)?;
        let mut hasher = Sha256::new();
        let mut byte_count = 0_u64;

        while let Some(chunk) = field.chunk().await.map_err(|_| StatusCode::BAD_REQUEST)? {
            output.write_all(&chunk).await.map_err(|_| StatusCode::INTERNAL_SERVER_ERROR)?;
            hasher.update(&chunk);
            byte_count += chunk.len() as u64;
        }
        output.flush().await.map_err(|_| StatusCode::INTERNAL_SERVER_ERROR)?;
        saved.push(SavedFile {
            name: destination.file_name().unwrap_or_default().to_string_lossy().to_string(),
            bytes: byte_count,
            sha256: hex::encode(hasher.finalize()),
        });
    }
    if saved.is_empty() {
        return Err(StatusCode::BAD_REQUEST);
    }
    Ok(Json(UploadResponse { files: saved }))
}

fn sanitize_filename(raw: &str) -> String {
    let leaf = Path::new(raw)
        .file_name()
        .and_then(|name| name.to_str())
        .unwrap_or("received-file.bin");
    let cleaned: String = leaf
        .chars()
        .filter(|character| character.is_ascii_alphanumeric() || ".-_ ()[]".contains(*character))
        .take(160)
        .collect();
    if cleaned.trim().is_empty() || cleaned == "." || cleaned == ".." {
        "received-file.bin".to_string()
    } else {
        cleaned
    }
}

fn unique_destination(directory: &Path, filename: &str) -> PathBuf {
    let original = Path::new(filename);
    let stem = original.file_stem().and_then(|v| v.to_str()).unwrap_or("received-file");
    let extension = original.extension().and_then(|v| v.to_str()).unwrap_or("");
    let mut candidate = directory.join(filename);
    let mut index = 1_u32;
    while candidate.exists() {
        let next_name = if extension.is_empty() {
            format!("{stem} ({index})")
        } else {
            format!("{stem} ({index}).{extension}")
        };
        candidate = directory.join(next_name);
        index += 1;
    }
    candidate
}

#[cfg(test)]
mod tests {
    use super::sanitize_filename;

    #[test]
    fn strips_path_components_and_unsafe_characters() {
        assert_eq!(sanitize_filename("../../report?.pdf"), "report.pdf");
        assert_eq!(sanitize_filename(".."), "received-file.bin");
    }
}
