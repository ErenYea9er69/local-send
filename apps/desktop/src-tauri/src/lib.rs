mod network;

use rand::{distributions::Alphanumeric, Rng};
use serde::Serialize;
use std::{
    net::IpAddr,
    path::PathBuf,
    sync::{atomic::AtomicBool, Arc},
    time::{Duration, Instant},
};
use tauri::{Emitter, Manager, State};
use uuid::Uuid;

pub const DISCOVERY_PORT: u16 = 45873;
pub const API_PORT: u16 = 45874;

pub struct AppState {
    pub id: String,
    pub name: String,
    pub pairing_code: String,
    pub pairing_expires_at: Instant,
    pub download_dir: PathBuf,
    pub accept_files: AtomicBool,
    pub paired_devices: tokio::sync::Mutex<std::collections::HashMap<String, String>>,
}
pub type SharedState = Arc<AppState>;

impl AppState {
    fn new() -> Result<SharedState, Box<dyn std::error::Error>> {
        let download_dir = dirs::download_dir()
            .unwrap_or_else(std::env::temp_dir)
            .join("LanBridge");
        std::fs::create_dir_all(&download_dir)?;

        let pairing_code: String = rand::thread_rng()
            .sample_iter(&Alphanumeric)
            .take(10)
            .map(char::from)
            .collect::<String>()
            .to_uppercase();

        let name = hostname::get()
            .ok()
            .and_then(|v| v.into_string().ok())
            .filter(|v| !v.trim().is_empty())
            .unwrap_or_else(|| "Windows Desktop".to_string());

        Ok(Arc::new(Self {
            id: Uuid::new_v4().to_string(),
            name,
            pairing_code,
            pairing_expires_at: Instant::now() + Duration::from_secs(600),
            download_dir,
            accept_files: AtomicBool::new(false),
            paired_devices: tokio::sync::Mutex::new(std::collections::HashMap::new()),
        }))
    }
}

#[derive(Serialize)]
struct AppStatus {
    id: String,
    name: String,
    address: String,
    port: u16,
    pairing_code: String,
    pairing_expires_in_seconds: u64,
    download_dir: String,
    accept_files: bool,
}

#[tauri::command]
fn get_app_status(state: State<'_, SharedState>) -> AppStatus {
    let address = local_ip_address::local_ip()
        .unwrap_or(IpAddr::from([127, 0, 0, 1]))
        .to_string();
    AppStatus {
        id: state.id.clone(),
        name: state.name.clone(),
        address,
        port: API_PORT,
        pairing_code: state.pairing_code.clone(),
        pairing_expires_in_seconds: state
            .pairing_expires_at
            .saturating_duration_since(Instant::now())
            .as_secs(),
        download_dir: state.download_dir.to_string_lossy().to_string(),
        accept_files: state.accept_files.load(std::sync::atomic::Ordering::Relaxed),
    }
}

#[tauri::command]
fn set_accept_files(enabled: bool, state: State<'_, SharedState>) {
    state.accept_files.store(enabled, std::sync::atomic::Ordering::Relaxed);
}

#[cfg_attr(mobile, tauri::mobile_entry_point)]
pub fn run() {
    tauri::Builder::default()
        .setup(|app| {
            let state = AppState::new()?;
            app.manage(state.clone());
            let handle = app.handle().clone();
            tauri::async_runtime::spawn(async move {
                if let Err(error) = network::start_services(handle.clone(), state).await {
                    let _ = handle.emit("service-error", error.to_string());
                }
            });
            Ok(())
        })
        .invoke_handler(tauri::generate_handler![get_app_status, set_accept_files])
        .run(tauri::generate_context!())
        .expect("error while running LanBridge");
}
