import { useEffect, useMemo, useState } from "react";
import { invoke } from "@tauri-apps/api/core";
import { listen } from "@tauri-apps/api/event";
import {
  Activity, ArrowDownToLine, ArrowLeftRight, Check, CircleHelp, Computer,
  Copy, FolderOpen, History, Laptop, LockKeyhole, Monitor, Network,
  QrCode, Settings, ShieldCheck, Smartphone, Wifi, X,
} from "lucide-react";

type Device = {
  id: string;
  name: string;
  platform: string;
  address: string;
  port: number;
};

type AppStatus = {
  id: string;
  name: string;
  address: string;
  port: number;
  pairing_code: string;
  pairing_expires_in_seconds: number;
  download_dir: string;
  accept_files: boolean;
};

type NavKey = "Home" | "File Transfer" | "Remote Control" | "Devices" | "History" | "Settings";

const navItems: { label: NavKey; icon: typeof Activity }[] = [
  { label: "Home", icon: Activity },
  { label: "File Transfer", icon: ArrowLeftRight },
  { label: "Remote Control", icon: Monitor },
  { label: "Devices", icon: Computer },
  { label: "History", icon: History },
  { label: "Settings", icon: Settings },
];

export default function App() {
  const [page, setPage] = useState<NavKey>("Home");
  const [status, setStatus] = useState<AppStatus | null>(null);
  const [devices, setDevices] = useState<Device[]>([]);
  const [serviceError, setServiceError] = useState("");
  const [copied, setCopied] = useState(false);
  const [events, setEvents] = useState<string[]>([]);

  useEffect(() => {
    invoke<AppStatus>("get_app_status").then(setStatus).catch((e) => setServiceError(String(e)));
    const unlistenDevice = listen<Device>("device-found", (event) => {
      const next = event.payload;
      setDevices((old) => [next, ...old.filter((d) => d.id !== next.id)].slice(0, 32));
    });
    const unlistenError = listen<string>("service-error", (event) => setServiceError(event.payload));
    return () => {
      void unlistenDevice.then((fn) => fn());
      void unlistenError.then((fn) => fn());
    };
  }, []);

  const updateAccept = async (enabled: boolean) => {
    try {
      await invoke("set_accept_files", { enabled });
      setStatus((s) => s ? { ...s, accept_files: enabled } : s);
      setEvents((old) => [`Receiving ${enabled ? "enabled" : "disabled"}`, ...old].slice(0, 12));
    } catch (error) {
      setServiceError(String(error));
    }
  };

  const copyCode = async () => {
    if (!status) return;
    await navigator.clipboard.writeText(status.pairing_code);
    setCopied(true);
    window.setTimeout(() => setCopied(false), 1600);
  };

  const title = useMemo(() => page === "Home" ? "Your local network" : page, [page]);

  return (
    <div className="shell">
      <aside className="sidebar">
        <div className="brand"><div className="brand-mark"><ArrowLeftRight size={20} /></div><div><b>LanBridge</b><span>LOCAL CONNECTIONS</span></div></div>
        <div className="nav-label">WORKSPACE</div>
        <nav>{navItems.map(({ label, icon: Icon }) => (
          <button key={label} className={`nav-item ${page === label ? "active" : ""}`} onClick={() => setPage(label)}>
            <Icon size={18} strokeWidth={1.8} /><span>{label}</span>{label === "Remote Control" && <span className="soon">SOON</span>}
          </button>
        ))}</nav>
        <div className="sidebar-bottom"><div className="network-pill"><span className="pulse" /> LAN service active</div><span className="build-label">Version 0.1.0 · Prototype</span></div>
      </aside>

      <main className="main">
        <header className="topbar"><div className="crumb">LanBridge <span>/</span> {page}</div><div className="topbar-right"><span className="secure-label"><LockKeyhole size={14} /> LAN only</span><div className="avatar">LB</div></div></header>
        <div className="content">
          <div className="page-heading"><div><div className="eyebrow">DEVICE WORKSPACE</div><h1>{title}</h1><p>Move files directly between devices on your local network.</p></div><div className="connection-status"><span className="pulse" /> Listening for devices</div></div>
          {serviceError && <div className="error-banner"><CircleHelp size={17} /><span>{serviceError}</span><button onClick={() => setServiceError("")}><X size={16} /></button></div>}

          {page === "Home" && <>
            <section className="hero-card">
              <div className="hero-copy"><div className="hero-kicker"><Wifi size={15} /> YOUR PRIVATE NETWORK</div><h2>Connected locally.<br /><span>Ready to share.</span></h2><p>Your desktop is visible to compatible devices on this network. Internet access is not required.</p><div className="hero-actions"><button className="primary-btn" onClick={() => setPage("File Transfer")}><ArrowLeftRight size={17} /> Open file transfer</button><button className="ghost-btn" onClick={() => setPage("Devices")}>View devices <span>→</span></button></div></div>
              <div className="hero-art"><div className="orbit orbit-one" /><div className="orbit orbit-two" /><div className="device-core"><Laptop size={48} strokeWidth={1.15} /><span className="core-dot" /></div><div className="floating-device phone"><Smartphone size={22} /><i /></div><div className="floating-device pc"><Computer size={22} /><i /></div><div className="orbit-caption">DIRECT LAN LINK</div></div>
            </section>

            <div className="section-title"><div><h3>Nearby devices</h3><p>Devices announcing themselves on this network</p></div><span className="count-chip">{devices.length} found</span></div>
            <section className="device-grid">
              {devices.length === 0 ? <div className="empty-card"><div className="empty-icon"><Network size={22} /></div><b>No other devices yet</b><p>Open LanBridge on a phone connected to the same Wi-Fi or LAN.</p><button className="text-btn" onClick={() => setPage("Devices")}>Troubleshooting <span>→</span></button></div> : devices.slice(0, 4).map((device) => <DeviceCard key={device.id} device={device} />)}
            </section>
            <div className="lower-grid">
              <section className="panel pairing-panel"><div className="panel-top"><div><div className="eyebrow">QUICK PAIRING</div><h3>Connect a new device</h3></div><div className="panel-icon"><QrCode size={19} /></div></div><p>Enter this temporary code on your phone to approve the first file-transfer pairing.</p><div className="code-row"><div className="pair-code">{status?.pairing_code ?? "──────────"}</div><button className="copy-btn" onClick={copyCode} disabled={!status}>{copied ? <Check size={17} /> : <Copy size={17} />}</button></div><div className="code-foot"><span>Expires when the app closes or after 10 minutes</span><span className="code-time">Temporary</span></div></section>
              <section className="panel receive-panel"><div className="panel-top"><div><div className="eyebrow">INCOMING TRANSFERS</div><h3>Receive files</h3></div><div className="panel-icon"><ArrowDownToLine size={19} /></div></div><p>Choose whether paired phones can send files to this PC.</p><div className="toggle-row"><div><b>{status?.accept_files ? "Receiving is enabled" : "Receiving is disabled"}</b><span>{status?.accept_files ? "Paired devices can upload files." : "Approve transfers by enabling this switch."}</span></div><button aria-label="Toggle receiving" className={`switch ${status?.accept_files ? "on" : ""}`} onClick={() => void updateAccept(!status?.accept_files)}><i /></button></div></section>
            </div>
          </>}

          {page === "File Transfer" && <section className="panel wide-panel"><div className="panel-top"><div><div className="eyebrow">FILE SHARING</div><h2>Send files to this PC</h2></div><div className="panel-icon"><FolderOpen size={20} /></div></div><p>Choose a device in the mobile app, pair using the code shown on Home, then send one or more files. Files arrive in your LanBridge download folder.</p><div className="transfer-steps"><div><span>01</span><b>Enable receiving</b><small>Turn on incoming transfers from the Home page.</small></div><div><span>02</span><b>Pair your phone</b><small>Use the temporary code displayed on this PC.</small></div><div><span>03</span><b>Send from mobile</b><small>Select files in the Flutter app and start transfer.</small></div></div><div className="folder-path"><FolderOpen size={17} /><span>{status?.download_dir ?? "Loading download folder…"}</span></div><div className="note"><ShieldCheck size={17} /><span>Only paired device tokens can upload in this prototype. Network traffic is not encrypted yet. Use a trusted test network only.</span></div></section>}

          {page === "Remote Control" && <section className="panel wide-panel remote-disabled"><div className="remote-symbol"><Monitor size={35} /></div><div className="eyebrow">REMOTE PC CONTROL</div><h2>Remote control is not available yet</h2><p>This starter does not capture the PC screen or inject mouse and keyboard input. Those controls remain disabled until encrypted sessions, PC approval, granular permissions, and real-device testing are complete.</p><div className="remote-checks"><span><Check size={15} /> Visible permission workflow planned</span><span><Check size={15} /> Session revocation planned</span><span><LockKeyhole size={15} /> No hidden access endpoints</span></div></section>}

          {page === "Devices" && <section className="panel wide-panel"><div className="panel-top"><div><div className="eyebrow">DISCOVERY</div><h2>Devices on your LAN</h2></div><span className="count-chip">{devices.length} online</span></div><div className="device-list">{devices.length === 0 ? <div className="list-empty">No compatible devices detected. Check that both devices use the same non-isolated network.</div> : devices.map((device) => <DeviceRow key={device.id} device={device} />)}</div><div className="note"><Network size={17} /><span>Discovery uses UDP multicast. Some routers block multicast traffic. Manual IP connection is available in the mobile app.</span></div></section>}

          {page === "History" && <section className="panel wide-panel"><div className="panel-top"><div><div className="eyebrow">RECENT ACTIVITY</div><h2>Activity history</h2></div><div className="panel-icon"><History size={19} /></div></div>{events.length === 0 ? <div className="list-empty">No actions recorded in this session yet.</div> : <div className="event-list">{events.map((event, i) => <div key={`${event}-${i}`}><span className="event-dot" />{event}<small>Just now</small></div>)}</div>}</section>}

          {page === "Settings" && <section className="panel wide-panel"><div className="panel-top"><div><div className="eyebrow">PREFERENCES</div><h2>Device settings</h2></div><div className="panel-icon"><Settings size={19} /></div></div><div className="settings-list"><div><span>Device name</span><b>{status?.name ?? "Loading…"}</b></div><div><span>Local IPv4</span><b>{status?.address ?? "Detecting…"}</b></div><div><span>HTTP API port</span><b>45874</b></div><div><span>Discovery port</span><b>UDP 45873</b></div><div><span>Receive folder</span><b>{status?.download_dir ?? "Loading…"}</b></div></div><div className="note warning"><LockKeyhole size={17} /><span>Prototype security: LAN HTTP is unencrypted. Do not use this build for confidential files or untrusted networks.</span></div></section>}

          <footer className="footer"><span>LanBridge · Built for local connections</span><span>NO CLOUD · NO ACCOUNTS · NO RELAY</span></footer>
        </div>
      </main>
    </div>
  );
}

function DeviceCard({ device }: { device: Device }) {
  const MobileIcon = device.platform.toLowerCase().includes("android") || device.platform.toLowerCase().includes("ios") ? Smartphone : Laptop;
  return <div className="device-card"><div className="device-icon"><MobileIcon size={20} /></div><div className="device-meta"><b>{device.name}</b><span>{device.platform} · {device.address}</span></div><span className="online-indicator"><i /> Online</span></div>;
}

function DeviceRow({ device }: { device: Device }) {
  return <div className="device-row"><div className="device-icon"><Smartphone size={19} /></div><div className="device-meta"><b>{device.name}</b><span>{device.platform}</span></div><code>{device.address}:{device.port}</code><span className="online-indicator"><i /> Available</span></div>;
}
