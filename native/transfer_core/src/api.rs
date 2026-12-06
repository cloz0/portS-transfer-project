use std::collections::{BTreeMap, BTreeSet};
use std::fs::{File, OpenOptions};
use std::io::{Read, Write};
use std::net::{IpAddr, Ipv4Addr, Shutdown, TcpListener, TcpStream};
use std::path::Path;
use std::sync::{Mutex, OnceLock};
use std::time::{Duration, Instant, SystemTime, UNIX_EPOCH};

use mdns_sd::{ServiceDaemon, ServiceEvent, ServiceInfo};
use serde::{Deserialize, Serialize};
use snow::{Builder, HandshakeState, TransportState};

const MAX_FRAME_SIZE: usize = 16 * 1024;
const PAIRING_TIMEOUT: Duration = Duration::from_secs(60);
const NOISE_PARAMS: &str = "Noise_XX_25519_ChaChaPoly_BLAKE2s";
// File chunks are JSON-encoded before encryption, so the byte array expands
// substantially. Keep the plaintext comfortably below MAX_FRAME_SIZE.
const FILE_CHUNK_SIZE: usize = 1024;
const FILE_PROGRESS_INTERVAL: u64 = 1024 * 1024;
const MAX_FILE_SIZE: u64 = 4 * 1024 * 1024 * 1024;
const MAX_PENDING_PAIRINGS: usize = 32;
const MAX_PENDING_FILE_OFFERS: usize = 64;

#[derive(Debug, Clone)]
pub struct DiscoveredDevice {
    pub name: String,
    pub platform: String,
    pub address: String,
    pub port: u16,
    pub device_id: String,
    pub protocol_version: String,
}

#[derive(Debug, Clone)]
pub struct IncomingPairingRequest {
    pub request_id: String,
    pub device_id: String,
    pub device_name: String,
    pub protocol_version: String,
    pub address: String,
    pub security_code: String,
}

#[derive(Debug, Clone)]
pub struct IncomingFileOffer {
    pub request_id: String,
    pub device_id: String,
    pub file_name: String,
    pub file_size: u64,
}

#[derive(Debug, Clone)]
pub struct DeviceSessionEvent {
    pub device_id: String,
    pub kind: String,
}

#[derive(Debug, Clone)]
pub struct TransferProgress {
    pub transfer_id: String,
    pub device_id: String,
    pub file_name: String,
    pub transferred_bytes: u64,
    pub total_bytes: u64,
    pub direction: String,
    pub state: String,
}

#[derive(Debug, Serialize, Deserialize)]
struct PairingRequestWire {
    kind: String,
    request_id: String,
    device_id: String,
    device_name: String,
    protocol_version: String,
    handshake_message: Vec<u8>,
}

#[derive(Debug, Serialize, Deserialize)]
struct PairingHandshakeWire {
    kind: String,
    handshake_message: Vec<u8>,
}

#[derive(Debug, Serialize, Deserialize)]
struct PairingDecisionWire {
    accepted: bool,
    reason: String,
    device_id: String,
}

#[derive(Debug, Serialize, Deserialize)]
struct FileOfferWire {
    kind: String,
    request_id: String,
    file_name: String,
    file_size: u64,
}

#[derive(Debug, Serialize, Deserialize)]
struct FileDecisionWire {
    kind: String,
    accepted: bool,
    reason: String,
}

#[derive(Debug, Serialize, Deserialize)]
struct FileChunkWire {
    kind: String,
    request_id: String,
    offset: u64,
    data: Vec<u8>,
}

#[derive(Debug, Serialize, Deserialize)]
struct FileResultWire {
    kind: String,
    ok: bool,
    reason: String,
}

#[derive(Debug, Serialize, Deserialize)]
struct FileProgressWire {
    kind: String,
    request_id: String,
    transferred_bytes: u64,
}

#[derive(Debug, Serialize, Deserialize)]
struct SessionControlWire {
    kind: String,
}

struct PendingPairing {
    stream: TcpStream,
    handshake: HandshakeState,
    device_id: String,
    created_at: Instant,
}

struct SecureSession {
    stream: TcpStream,
    transport: TransportState,
    device_id: String,
    read_buffer: Vec<u8>,
}

struct PendingFileOffer {
    device_id: String,
    offer: IncomingFileOffer,
    created_at: Instant,
}

struct LocalService {
    daemon: ServiceDaemon,
    listener: TcpListener,
    device_id: String,
    pending: BTreeMap<String, PendingPairing>,
    sessions: BTreeMap<String, SecureSession>,
    pending_file_offers: BTreeMap<String, PendingFileOffer>,
    session_events: Vec<DeviceSessionEvent>,
}

static LOCAL_SERVICE: OnceLock<Mutex<Option<LocalService>>> = OnceLock::new();
static TRANSFER_PROGRESS: OnceLock<Mutex<BTreeMap<String, TransferProgress>>> = OnceLock::new();
static CANCELLED_TRANSFERS: OnceLock<Mutex<BTreeSet<String>>> = OnceLock::new();
static TRANSFER_STREAMS: OnceLock<Mutex<BTreeMap<String, TcpStream>>> = OnceLock::new();

fn local_service_slot() -> &'static Mutex<Option<LocalService>> {
    LOCAL_SERVICE.get_or_init(|| Mutex::new(None))
}

fn transfer_progress_slot() -> &'static Mutex<BTreeMap<String, TransferProgress>> {
    TRANSFER_PROGRESS.get_or_init(|| Mutex::new(BTreeMap::new()))
}

fn cancelled_transfers_slot() -> &'static Mutex<BTreeSet<String>> {
    CANCELLED_TRANSFERS.get_or_init(|| Mutex::new(BTreeSet::new()))
}

fn transfer_streams_slot() -> &'static Mutex<BTreeMap<String, TcpStream>> {
    TRANSFER_STREAMS.get_or_init(|| Mutex::new(BTreeMap::new()))
}

fn is_transfer_cancelled(transfer_id: &str) -> bool {
    cancelled_transfers_slot()
        .lock()
        .map(|cancelled| cancelled.contains(transfer_id))
        .unwrap_or(false)
}

fn clear_transfer_cancellation(transfer_id: &str) {
    if let Ok(mut cancelled) = cancelled_transfers_slot().lock() {
        cancelled.remove(transfer_id);
    }
}

/// Requests cancellation of an active transfer on this device.
pub fn cancel_transfer(transfer_id: String) -> Result<(), String> {
    if transfer_id.is_empty() || transfer_id.len() > 128 {
        return Err("Geçersiz aktarım kimliği".to_owned());
    }
    cancelled_transfers_slot()
        .lock()
        .map_err(|_| "Aktarım iptal kilidi kullanılamıyor".to_owned())?
        .insert(transfer_id.clone());
    set_transfer_state(&transfer_id, "cancelled");
    if let Ok(mut streams) = transfer_streams_slot().lock() {
        if let Some(stream) = streams.remove(&transfer_id) {
            let _ = stream.shutdown(Shutdown::Both);
        }
    }
    Ok(())
}

fn register_transfer_stream(transfer_id: &str, stream: &TcpStream) -> Result<(), String> {
    let cloned = stream.try_clone().map_err(|error| error.to_string())?;
    transfer_streams_slot()
        .lock()
        .map_err(|_| "Aktarım bağlantısı kilitlenemiyor".to_owned())?
        .insert(transfer_id.to_owned(), cloned);
    Ok(())
}

fn remove_transfer_stream(transfer_id: &str) {
    if let Ok(mut streams) = transfer_streams_slot().lock() {
        streams.remove(transfer_id);
    }
}

fn start_transfer_progress(
    transfer_id: &str,
    device_id: &str,
    file_name: &str,
    total_bytes: u64,
    direction: &str,
) {
    if let Ok(mut progress) = transfer_progress_slot().lock() {
        progress.insert(
            transfer_id.to_owned(),
            TransferProgress {
                transfer_id: transfer_id.to_owned(),
                device_id: device_id.to_owned(),
                file_name: file_name.to_owned(),
                transferred_bytes: 0,
                total_bytes,
                direction: direction.to_owned(),
                state: "active".to_owned(),
            },
        );
    }
}

fn update_transfer_progress(transfer_id: &str, transferred_bytes: u64, state: &str) {
    if let Ok(mut progress) = transfer_progress_slot().lock() {
        if let Some(item) = progress.get_mut(transfer_id) {
            item.transferred_bytes = transferred_bytes.min(item.total_bytes);
            item.state = state.to_owned();
        }
    }
}

fn set_transfer_state(transfer_id: &str, state: &str) {
    if let Ok(mut progress) = transfer_progress_slot().lock() {
        if let Some(item) = progress.get_mut(transfer_id) {
            item.state = state.to_owned();
        }
    }
}

/// Returns active and recently completed file transfers.
pub fn poll_transfer_progress() -> Result<Vec<TransferProgress>, String> {
    let progress = transfer_progress_slot()
        .lock()
        .map_err(|_| "Aktarım ilerlemesi okunamıyor".to_owned())?;
    Ok(progress.values().cloned().collect())
}

/// Returns the discovery protocol version used by the Rust core.
pub fn protocol_version() -> String {
    crate::PROTOCOL_VERSION.to_owned()
}

/// Opens a local TCP endpoint and advertises this device over mDNS.
///
/// Starts the authenticated discovery and transfer listener.
pub fn start_local_service(
    instance_name: String,
    device_id: String,
    platform: String,
) -> Result<u16, String> {
    validate_device_id(&device_id)?;
    validate_device_name(&instance_name)?;
    validate_device_name(&platform)?;
    // Release an older listener first. This matters during Flutter hot restart,
    // where the Rust process can survive while Dart starts main() again.
    {
        let mut slot = local_service_slot()
            .lock()
            .map_err(|_| "Yerel servis kilidi kullanılamıyor".to_owned())?;
        if let Some(previous) = slot.take() {
            let _ = previous.daemon.shutdown();
            drop(previous.listener);
        }
    }

    // A stable port makes desktop firewall configuration predictable. Because
    // the listener uses the wildcard IPv4 address for multi-interface LAN
    // support, every accepted peer is checked before any frame is read.
    let listener = TcpListener::bind(("0.0.0.0", crate::PAIRING_PORT)).map_err(|error| {
        format!(
            "Yerel servis portu açılamadı ({}): {error}",
            crate::PAIRING_PORT
        )
    })?;
    listener
        .set_nonblocking(true)
        .map_err(|error| error.to_string())?;
    let port = listener
        .local_addr()
        .map_err(|error| error.to_string())?
        .port();
    let daemon = ServiceDaemon::new().map_err(|error| error.to_string())?;

    let host_name = format!("{}.local.", device_id);
    let properties = [
        ("id", device_id.as_str()),
        ("v", crate::PROTOCOL_VERSION),
        ("platform", platform.as_str()),
    ];
    let service = ServiceInfo::new(
        crate::SERVICE_TYPE,
        &instance_name,
        &host_name,
        &[] as &[std::net::IpAddr],
        port,
        &properties[..],
    )
    .map_err(|error| error.to_string())?
    .enable_addr_auto();
    daemon
        .register(service)
        .map_err(|error| error.to_string())?;

    let mut slot = local_service_slot()
        .lock()
        .map_err(|_| "Yerel servis kilidi kullanılamıyor".to_owned())?;
    *slot = Some(LocalService {
        daemon,
        listener,
        device_id,
        pending: BTreeMap::new(),
        sessions: BTreeMap::new(),
        pending_file_offers: BTreeMap::new(),
        session_events: Vec::new(),
    });
    Ok(port)
}

pub fn stop_local_service() -> Result<(), String> {
    let mut slot = local_service_slot()
        .lock()
        .map_err(|_| "Yerel servis kilidi kullanılamıyor".to_owned())?;
    if let Some(service) = slot.take() {
        service
            .daemon
            .shutdown()
            .map_err(|error| error.to_string())?;
        drop(service.listener);
    }
    Ok(())
}

/// Sends a user-visible pairing request to a discovered device.
///
/// This is only the request transport. It does not authorize a device or
/// exchange files; the receiver must still display and approve the request.
pub fn send_pairing_request(
    address: String,
    port: u16,
    device_id: String,
    device_name: String,
) -> Result<String, String> {
    validate_device_id(&device_id)?;
    validate_device_name(&device_name)?;
    let endpoint = if address.contains(':') {
        format!("[{address}]:{port}")
    } else {
        format!("{address}:{port}")
    };
    let socket = endpoint
        .parse()
        .map_err(|error| format!("Geçersiz cihaz adresi: {error}"))?;
    let mut stream = TcpStream::connect_timeout(&socket, Duration::from_secs(2))
        .map_err(|error| format!("Cihaza bağlanılamadı: {error}"))?;
    stream
        .set_read_timeout(Some(PAIRING_TIMEOUT))
        .and_then(|_| stream.set_write_timeout(Some(Duration::from_secs(2))))
        .map_err(|error| error.to_string())?;

    let params = NOISE_PARAMS
        .parse()
        .map_err(|error| format!("Güvenli protokol başlatılamadı: {error}"))?;
    let builder = Builder::new(params);
    let keypair = builder
        .generate_keypair()
        .map_err(|error| format!("Yerel özel anahtar oluşturulamadı: {error}"))?;
    let mut handshake = builder
        .local_private_key(&keypair.private)
        .map_err(|error| format!("Yerel özel anahtar ayarlanamadı: {error}"))?
        .build_initiator()
        .map_err(|error| format!("Güvenli oturum başlatılamadı: {error}"))?;
    let mut handshake_message = vec![0; 1024];
    let length = handshake
        .write_message(&[], &mut handshake_message)
        .map_err(|error| format!("Güvenli istek oluşturulamadı: {error}"))?;
    handshake_message.truncate(length);

    let request_id = SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .map_err(|error| error.to_string())?
        .as_nanos()
        .to_string();
    let request = PairingRequestWire {
        kind: "pairing_request".to_owned(),
        request_id,
        device_id,
        device_name,
        protocol_version: crate::PROTOCOL_VERSION.to_owned(),
        handshake_message,
    };
    write_frame(&mut stream, &request)?;

    let response: PairingHandshakeWire = read_frame(&mut stream)?;
    if response.kind != "pairing_handshake" {
        return Err("Geçersiz güvenli oturum cevabı".to_owned());
    }
    let mut payload = [0_u8; 1024];
    handshake
        .read_message(&response.handshake_message, &mut payload)
        .map_err(|error| format!("Güvenli oturum doğrulanamadı: {error}"))?;
    let security_code = security_code(handshake.get_handshake_hash());
    let mut final_message = vec![0; 1024];
    let length = handshake
        .write_message(&[], &mut final_message)
        .map_err(|error| format!("Güvenli oturum tamamlanamadı: {error}"))?;
    final_message.truncate(length);
    write_frame(&mut stream, &final_message)?;

    let mut transport = handshake
        .into_transport_mode()
        .map_err(|error| format!("Şifreli kanala geçilemedi: {error}"))?;
    let encrypted: Vec<u8> = read_frame(&mut stream)?;
    let mut decision_payload = vec![0; MAX_FRAME_SIZE];
    let length = transport
        .read_message(&encrypted, &mut decision_payload)
        .map_err(|error| format!("Şifreli cevap doğrulanamadı: {error}"))?;
    let decision: PairingDecisionWire = serde_json::from_slice(&decision_payload[..length])
        .map_err(|error| format!("Geçersiz eşleştirme cevabı: {error}"))?;
    if decision.accepted {
        stream
            .set_nonblocking(true)
            .map_err(|error| error.to_string())?;
        let mut slot = local_service_slot()
            .lock()
            .map_err(|_| "Yerel servis kilidi kullanılamıyor".to_owned())?;
        let service = slot
            .as_mut()
            .ok_or_else(|| "Yerel servis çalışmıyor".to_owned())?;
        service.sessions.insert(
            decision.device_id.clone(),
            SecureSession {
                stream,
                transport,
                device_id: decision.device_id,
                read_buffer: Vec::new(),
            },
        );
        Ok(security_code)
    } else {
        Err(if decision.reason.is_empty() {
            "Eşleştirme isteği reddedildi".to_owned()
        } else {
            decision.reason
        })
    }
}

/// Accepts or rejects a pending request through its encrypted Noise channel.
pub fn respond_to_pairing_request(request_id: String, accepted: bool) -> Result<(), String> {
    let mut slot = local_service_slot()
        .lock()
        .map_err(|_| "Yerel servis kilidi kullanılamıyor".to_owned())?;
    let service = slot
        .as_mut()
        .ok_or_else(|| "Yerel servis çalışmıyor".to_owned())?;
    let mut pending = service
        .pending
        .remove(&request_id)
        .ok_or_else(|| "Eşleştirme isteği artık beklemede değil".to_owned())?;

    let final_message: Vec<u8> = read_frame(&mut pending.stream)?;
    let mut payload = [0_u8; 1024];
    pending
        .handshake
        .read_message(&final_message, &mut payload)
        .map_err(|error| format!("Güvenli oturum tamamlanamadı: {error}"))?;
    let mut transport = pending
        .handshake
        .into_transport_mode()
        .map_err(|error| format!("Şifreli kanala geçilemedi: {error}"))?;
    let decision = serde_json::to_vec(&PairingDecisionWire {
        accepted,
        reason: if accepted {
            String::new()
        } else {
            "Karşı cihaz isteği reddetti".to_owned()
        },
        device_id: service.device_id.clone(),
    })
    .map_err(|error| error.to_string())?;
    let mut encrypted = vec![0; MAX_FRAME_SIZE];
    let length = transport
        .write_message(&decision, &mut encrypted)
        .map_err(|error| format!("Şifreli cevap oluşturulamadı: {error}"))?;
    encrypted.truncate(length);
    write_frame(&mut pending.stream, &encrypted)?;
    if accepted {
        pending
            .stream
            .set_nonblocking(true)
            .map_err(|error| error.to_string())?;
        service.sessions.insert(
            pending.device_id.clone(),
            SecureSession {
                stream: pending.stream,
                transport,
                device_id: pending.device_id,
                read_buffer: Vec::new(),
            },
        );
    }
    Ok(())
}

/// Removes an accepted session and any pending file offers for a device.
pub fn forget_device(device_id: String) -> Result<(), String> {
    let active_transfers: Vec<String> = transfer_progress_slot()
        .lock()
        .map_err(|_| "Aktarım ilerlemesi okunamıyor".to_owned())?
        .values()
        .filter(|transfer| transfer.device_id == device_id && transfer.state == "active")
        .map(|transfer| transfer.transfer_id.clone())
        .collect();
    for transfer_id in active_transfers {
        let _ = cancel_transfer(transfer_id);
    }

    let mut slot = local_service_slot()
        .lock()
        .map_err(|_| "Yerel servis kilidi kullanılamıyor".to_owned())?;
    let service = slot
        .as_mut()
        .ok_or_else(|| "Yerel servis çalışmıyor".to_owned())?;
    if let Some(session) = service.sessions.get_mut(&device_id) {
        let _ = session.stream.set_nonblocking(false);
        let _ = write_encrypted(
            session,
            &SessionControlWire {
                kind: "forget_device".to_owned(),
            },
        );
    }
    service.sessions.remove(&device_id);
    service
        .pending_file_offers
        .retain(|_, offer| offer.device_id != device_id);
    Ok(())
}

/// Sends one file over an already accepted encrypted session.
pub fn send_file(device_id: String, path: String) -> Result<(), String> {
    validate_device_id(&device_id)?;
    let file_path = Path::new(&path);
    let source_file_name = file_path
        .file_name()
        .and_then(|name| name.to_str())
        .ok_or_else(|| "Dosya adı okunamadı".to_owned())?
        .to_owned();
    validate_file_name(&source_file_name)?;
    let file_name = transfer_file_name(&source_file_name);
    let metadata = std::fs::metadata(file_path).map_err(|error| error.to_string())?;
    if !metadata.is_file() {
        return Err("Seçilen yol bir dosya değil".to_owned());
    }
    if metadata.len() > MAX_FILE_SIZE {
        return Err("Dosya 4 GB sınırını aşıyor".to_owned());
    }
    let mut file = File::open(file_path).map_err(|error| error.to_string())?;
    let mut slot = local_service_slot()
        .lock()
        .map_err(|_| "Yerel servis kilidi kullanılamıyor".to_owned())?;
    let service = slot
        .as_mut()
        .ok_or_else(|| "Yerel servis çalışmıyor".to_owned())?;
    let session = service
        .sessions
        .get_mut(&device_id)
        .ok_or_else(|| "Bu cihazla güvenli oturum bulunamadı".to_owned())?;
    session
        .stream
        .set_nonblocking(false)
        .map_err(|error| error.to_string())?;
    session
        .stream
        .set_read_timeout(Some(PAIRING_TIMEOUT))
        .map_err(|error| error.to_string())?;

    let request_id = unique_id();
    clear_transfer_cancellation(&request_id);
    start_transfer_progress(&request_id, &device_id, &file_name, metadata.len(), "sent");
    register_transfer_stream(&request_id, &session.stream)?;
    let offer = FileOfferWire {
        kind: "file_offer".to_owned(),
        request_id: request_id.clone(),
        file_name: file_name.clone(),
        file_size: metadata.len(),
    };
    let transfer_result = (|| -> Result<(), String> {
        write_encrypted(session, &offer)?;
        let decision: FileDecisionWire = read_encrypted(session)?;
        if !decision.accepted {
            return Err(if decision.reason.is_empty() {
                "Dosya aktarımı reddedildi".to_owned()
            } else {
                decision.reason
            });
        }

        let mut offset = 0_u64;
        let mut chunk = vec![0_u8; FILE_CHUNK_SIZE];
        loop {
            if is_transfer_cancelled(&request_id) {
                let _ = write_encrypted(
                    session,
                    &FileResultWire {
                        kind: "file_cancelled".to_owned(),
                        ok: false,
                        reason: "Aktarım kullanıcı tarafından iptal edildi".to_owned(),
                    },
                );
                return Err("Aktarım iptal edildi".to_owned());
            }
            let count = file.read(&mut chunk).map_err(|error| error.to_string())?;
            if count == 0 {
                break;
            }
            write_encrypted(
                session,
                &FileChunkWire {
                    kind: "file_chunk".to_owned(),
                    request_id: request_id.clone(),
                    offset,
                    data: chunk[..count].to_vec(),
                },
            )?;
            offset += count as u64;
            update_transfer_progress(&request_id, offset, "active");
            if offset % FILE_PROGRESS_INTERVAL == 0 {
                let progress = read_file_progress(session, &request_id)?;
                if progress.kind != "file_progress"
                    || progress.request_id != request_id
                    || progress.transferred_bytes != offset
                {
                    return Err("Aktarım ilerlemesi doğrulanamadı".to_owned());
                }
                update_transfer_progress(&request_id, progress.transferred_bytes, "active");
            }
        }
        write_encrypted(
            session,
            &FileResultWire {
                kind: "file_complete".to_owned(),
                ok: true,
                reason: String::new(),
            },
        )?;
        let result: FileResultWire = read_encrypted(session)?;
        if result.ok {
            Ok(())
        } else {
            Err(if result.reason.is_empty() {
                "Dosya kaydedilemedi".to_owned()
            } else {
                result.reason
            })
        }
    })();
    let restore_result = session.stream.set_nonblocking(true);
    match (transfer_result, restore_result) {
        (Ok(()), Ok(())) => {
            remove_transfer_stream(&request_id);
            clear_transfer_cancellation(&request_id);
            update_transfer_progress(&request_id, metadata.len(), "completed");
            Ok(())
        }
        (Err(error), _) => {
            let state = if is_transfer_cancelled(&request_id) || error == "Aktarım iptal edildi" {
                "cancelled"
            } else {
                "failed"
            };
            set_transfer_state(&request_id, state);
            remove_transfer_stream(&request_id);
            clear_transfer_cancellation(&request_id);
            Err(error)
        }
        (Ok(()), Err(error)) => {
            set_transfer_state(&request_id, "failed");
            remove_transfer_stream(&request_id);
            clear_transfer_cancellation(&request_id);
            Err(error.to_string())
        }
    }
}

/// Returns file offers received through accepted encrypted sessions.
pub fn poll_file_offers() -> Result<Vec<IncomingFileOffer>, String> {
    let mut slot = local_service_slot()
        .lock()
        .map_err(|_| "Yerel servis kilidi kullanılamıyor".to_owned())?;
    let service = slot
        .as_mut()
        .ok_or_else(|| "Yerel servis çalışmıyor".to_owned())?;
    service
        .pending_file_offers
        .retain(|_, offer| offer.created_at.elapsed() <= PAIRING_TIMEOUT);
    let mut offers = Vec::new();
    let mut forgotten_sessions = Vec::new();
    let mut closed_sessions = Vec::new();
    let session_ids: Vec<String> = service.sessions.keys().cloned().collect();
    for session_id in session_ids {
        let Some(session) = service.sessions.get_mut(&session_id) else {
            continue;
        };
        let encrypted: Vec<u8> = match try_read_frame(&mut session.stream, &mut session.read_buffer)
        {
            Ok(Some(encrypted)) => encrypted,
            Ok(None) => continue,
            Err(error) if error == "Güvenli oturum kapandı" => {
                closed_sessions.push(session_id.clone());
                continue;
            }
            Err(error) => return Err(error),
        };
        let payload: Vec<u8> = read_encrypted_payload(session, &encrypted)?;
        let message: serde_json::Value = serde_json::from_slice(&payload)
            .map_err(|error| format!("Geçersiz oturum mesajı: {error}"))?;
        if message.get("kind").and_then(serde_json::Value::as_str) == Some("forget_device") {
            forgotten_sessions.push(session.device_id.clone());
            continue;
        }
        let offer: FileOfferWire = serde_json::from_slice(&payload)
            .map_err(|error| format!("Geçersiz dosya teklifi: {error}"))?;
        if offer.kind != "file_offer"
            || offer.request_id.len() > 128
            || validate_file_name(&offer.file_name).is_err()
            || offer.file_size > MAX_FILE_SIZE
        {
            continue;
        }
        let incoming = IncomingFileOffer {
            request_id: offer.request_id.clone(),
            device_id: session.device_id.clone(),
            file_name: offer.file_name,
            file_size: offer.file_size,
        };
        if service.pending_file_offers.len() >= MAX_PENDING_FILE_OFFERS
            || service.pending_file_offers.contains_key(&offer.request_id)
        {
            continue;
        }
        service.pending_file_offers.insert(
            offer.request_id,
            PendingFileOffer {
                device_id: session.device_id.clone(),
                offer: incoming.clone(),
                created_at: Instant::now(),
            },
        );
        offers.push(incoming);
    }
    for device_id in forgotten_sessions {
        service.sessions.remove(&device_id);
        service
            .pending_file_offers
            .retain(|_, offer| offer.device_id != device_id);
        service.session_events.push(DeviceSessionEvent {
            device_id,
            kind: "forgotten".to_owned(),
        });
    }
    for device_id in closed_sessions {
        service.sessions.remove(&device_id);
        service
            .pending_file_offers
            .retain(|_, offer| offer.device_id != device_id);
        service.session_events.push(DeviceSessionEvent {
            device_id,
            kind: "disconnected".to_owned(),
        });
    }
    Ok(offers)
}

/// Returns session state changes received from paired devices.
pub fn poll_session_events() -> Result<Vec<DeviceSessionEvent>, String> {
    let mut slot = local_service_slot()
        .lock()
        .map_err(|_| "Yerel servis kilidi kullanılamıyor".to_owned())?;
    let service = slot
        .as_mut()
        .ok_or_else(|| "Yerel servis çalışmıyor".to_owned())?;
    Ok(std::mem::take(&mut service.session_events))
}

/// Accepts or rejects a file offer and, when accepted, writes it to disk.
pub fn respond_to_file_offer(
    request_id: String,
    destination_path: String,
    accepted: bool,
) -> Result<(), String> {
    let mut slot = local_service_slot()
        .lock()
        .map_err(|_| "Yerel servis kilidi kullanılamıyor".to_owned())?;
    let service = slot
        .as_mut()
        .ok_or_else(|| "Yerel servis çalışmıyor".to_owned())?;
    let pending = service
        .pending_file_offers
        .remove(&request_id)
        .ok_or_else(|| "Dosya teklifi artık beklemede değil".to_owned())?;
    let session = service
        .sessions
        .get_mut(&pending.device_id)
        .ok_or_else(|| "Bu cihazla güvenli oturum bulunamadı".to_owned())?;
    session
        .stream
        .set_nonblocking(false)
        .map_err(|error| error.to_string())?;
    session
        .stream
        .set_read_timeout(Some(PAIRING_TIMEOUT))
        .map_err(|error| error.to_string())?;
    let mut output = None;
    if accepted {
        match create_new_output(&destination_path) {
            Ok(file) => output = Some(file),
            Err(error) => {
                let reason = format!("Dosya hedefi açılamadı: {error}");
                let _ = write_encrypted(
                    session,
                    &FileDecisionWire {
                        kind: "file_decision".to_owned(),
                        accepted: false,
                        reason: reason.clone(),
                    },
                );
                let _ = session.stream.set_nonblocking(true);
                return Err(reason);
            }
        }
    }
    write_encrypted(
        session,
        &FileDecisionWire {
            kind: "file_decision".to_owned(),
            accepted,
            reason: if accepted {
                String::new()
            } else {
                "Dosya teklifi reddedildi".to_owned()
            },
        },
    )?;
    if !accepted {
        session
            .stream
            .set_nonblocking(true)
            .map_err(|error| error.to_string())?;
        return Ok(());
    }

    let mut output = output.ok_or_else(|| "Dosya hedefi hazırlanamadı".to_owned())?;
    clear_transfer_cancellation(&request_id);
    start_transfer_progress(
        &request_id,
        &pending.device_id,
        &pending.offer.file_name,
        pending.offer.file_size,
        "received",
    );
    register_transfer_stream(&request_id, &session.stream)?;
    let transfer_result = (|| -> Result<(), String> {
        let mut expected_offset = 0_u64;
        loop {
            if is_transfer_cancelled(&request_id) {
                let _ = write_encrypted(
                    session,
                    &FileResultWire {
                        kind: "file_cancelled".to_owned(),
                        ok: false,
                        reason: "Aktarım kullanıcı tarafından iptal edildi".to_owned(),
                    },
                );
                return Err("Aktarım iptal edildi".to_owned());
            }
            let encrypted: Vec<u8> = read_frame(&mut session.stream)?;
            let payload = read_encrypted_payload(session, &encrypted)?;
            if let Ok(chunk) = serde_json::from_slice::<FileChunkWire>(&payload) {
                if chunk.kind != "file_chunk"
                    || chunk.request_id != request_id
                    || chunk.offset != expected_offset
                {
                    return Err("Dosya parçası sırası doğrulanamadı".to_owned());
                }
                expected_offset += chunk.data.len() as u64;
                if expected_offset > pending.offer.file_size {
                    return Err("Dosya boyutu beklenenden büyük".to_owned());
                }
                output
                    .write_all(&chunk.data)
                    .map_err(|error| error.to_string())?;
                update_transfer_progress(&request_id, expected_offset, "active");
                if expected_offset % FILE_PROGRESS_INTERVAL == 0 {
                    write_encrypted(
                        session,
                        &FileProgressWire {
                            kind: "file_progress".to_owned(),
                            request_id: request_id.clone(),
                            transferred_bytes: expected_offset,
                        },
                    )?;
                }
                continue;
            }
            let complete: FileResultWire = serde_json::from_slice(&payload)
                .map_err(|error| format!("Geçersiz dosya sonlandırma mesajı: {error}"))?;
            if complete.kind == "file_cancelled" {
                return Err(if complete.reason.is_empty() {
                    "Aktarım iptal edildi".to_owned()
                } else {
                    complete.reason
                });
            }
            if complete.kind != "file_complete"
                || !complete.ok
                || expected_offset != pending.offer.file_size
            {
                return Err("Dosya aktarımı tamamlanamadı".to_owned());
            }
            write_encrypted(
                session,
                &FileResultWire {
                    kind: "file_result".to_owned(),
                    ok: true,
                    reason: String::new(),
                },
            )?;
            break;
        }
        Ok(())
    })();
    let restore_result = session.stream.set_nonblocking(true);
    match (transfer_result, restore_result) {
        (Ok(()), Ok(())) => {
            remove_transfer_stream(&request_id);
            clear_transfer_cancellation(&request_id);
            update_transfer_progress(&request_id, pending.offer.file_size, "completed");
            Ok(())
        }
        (Err(error), _) => {
            drop(output);
            let _ = std::fs::remove_file(&destination_path);
            let state = if is_transfer_cancelled(&request_id) || error == "Aktarım iptal edildi" {
                "cancelled"
            } else {
                "failed"
            };
            set_transfer_state(&request_id, state);
            remove_transfer_stream(&request_id);
            clear_transfer_cancellation(&request_id);
            Err(error)
        }
        (Ok(()), Err(error)) => {
            drop(output);
            let _ = std::fs::remove_file(&destination_path);
            set_transfer_state(&request_id, "failed");
            remove_transfer_stream(&request_id);
            clear_transfer_cancellation(&request_id);
            Err(error.to_string())
        }
    }
}

/// Returns pending pairing requests without accepting them automatically.
pub fn poll_pairing_requests() -> Result<Vec<IncomingPairingRequest>, String> {
    let mut slot = local_service_slot()
        .lock()
        .map_err(|_| "Yerel servis kilidi kullanılamıyor".to_owned())?;
    let Some(service) = slot.as_mut() else {
        return Ok(Vec::new());
    };
    service
        .pending
        .retain(|_, pending| pending.created_at.elapsed() <= PAIRING_TIMEOUT);

    let mut requests = Vec::new();
    loop {
        let (mut stream, peer) = match service.listener.accept() {
            Ok(connection) => connection,
            Err(error) if error.kind() == std::io::ErrorKind::WouldBlock => break,
            Err(error) => return Err(error.to_string()),
        };
        if !is_allowed_local_peer(peer.ip()) {
            continue;
        }
        stream
            .set_read_timeout(Some(Duration::from_millis(500)))
            .map_err(|error| error.to_string())?;
        let request: PairingRequestWire = match read_frame(&mut stream) {
            Ok(request) => request,
            Err(_) => continue,
        };
        if request.kind != "pairing_request"
            || request.protocol_version != crate::PROTOCOL_VERSION
            || validate_device_id(&request.device_id).is_err()
            || validate_device_name(&request.device_name).is_err()
            || request.handshake_message.len() > 1024
            || request.request_id.len() > 128
            || service.pending.len() >= MAX_PENDING_PAIRINGS
            || service.pending.contains_key(&request.request_id)
        {
            continue;
        }
        let params = NOISE_PARAMS
            .parse()
            .map_err(|error| format!("Güvenli protokol hazırlanamadı: {error}"))?;
        let builder = Builder::new(params);
        let keypair = builder
            .generate_keypair()
            .map_err(|error| format!("Yerel özel anahtar oluşturulamadı: {error}"))?;
        let mut handshake = builder
            .local_private_key(&keypair.private)
            .map_err(|error| format!("Yerel özel anahtar ayarlanamadı: {error}"))?
            .build_responder()
            .map_err(|error| format!("Güvenli oturum hazırlanamadı: {error}"))?;
        let mut payload = [0_u8; 1024];
        handshake
            .read_message(&request.handshake_message, &mut payload)
            .map_err(|error| format!("Güvenli istek doğrulanamadı: {error}"))?;
        let mut handshake_message = vec![0; 1024];
        let length = handshake
            .write_message(&[], &mut handshake_message)
            .map_err(|error| format!("Güvenli cevap oluşturulamadı: {error}"))?;
        handshake_message.truncate(length);
        write_frame(
            &mut stream,
            &PairingHandshakeWire {
                kind: "pairing_handshake".to_owned(),
                handshake_message,
            },
        )?;
        let security_code = security_code(handshake.get_handshake_hash());
        stream
            .set_read_timeout(Some(PAIRING_TIMEOUT))
            .map_err(|error| error.to_string())?;
        service.pending.insert(
            request.request_id.clone(),
            PendingPairing {
                stream,
                handshake,
                device_id: request.device_id.clone(),
                created_at: Instant::now(),
            },
        );
        requests.push(IncomingPairingRequest {
            request_id: request.request_id,
            device_id: request.device_id,
            device_name: request.device_name,
            protocol_version: request.protocol_version,
            address: peer.ip().to_string(),
            security_code,
        });
    }
    Ok(requests)
}

fn write_frame<T: Serialize>(stream: &mut TcpStream, value: &T) -> Result<(), String> {
    let payload = serde_json::to_vec(value).map_err(|error| error.to_string())?;
    write_bytes(stream, &payload)
}

fn write_encrypted<T: Serialize>(session: &mut SecureSession, value: &T) -> Result<(), String> {
    let payload = serde_json::to_vec(value).map_err(|error| error.to_string())?;
    let mut encrypted = vec![0_u8; MAX_FRAME_SIZE];
    let length = session
        .transport
        .write_message(&payload, &mut encrypted)
        .map_err(|error| {
            format!(
                "Şifreli mesaj oluşturulamadı ({} bayt): {error}",
                payload.len()
            )
        })?;
    encrypted.truncate(length);
    write_frame(&mut session.stream, &encrypted)
}

fn read_encrypted<T: for<'de> Deserialize<'de>>(session: &mut SecureSession) -> Result<T, String> {
    let encrypted: Vec<u8> = read_frame(&mut session.stream)?;
    let payload = read_encrypted_payload(session, &encrypted)?;
    serde_json::from_slice(&payload).map_err(|error| error.to_string())
}

fn read_file_progress(
    session: &mut SecureSession,
    request_id: &str,
) -> Result<FileProgressWire, String> {
    let encrypted: Vec<u8> = read_frame(&mut session.stream)?;
    let payload = read_encrypted_payload(session, &encrypted)?;
    let message: serde_json::Value = serde_json::from_slice(&payload)
        .map_err(|error| format!("Geçersiz aktarım ilerlemesi: {error}"))?;
    if message.get("kind").and_then(serde_json::Value::as_str) == Some("file_cancelled") {
        let cancelled: FileResultWire = serde_json::from_value(message)
            .map_err(|error| format!("Geçersiz iptal mesajı: {error}"))?;
        return Err(if cancelled.reason.is_empty() {
            "Aktarım iptal edildi".to_owned()
        } else {
            cancelled.reason
        });
    }
    let progress: FileProgressWire = serde_json::from_value(message)
        .map_err(|error| format!("Geçersiz aktarım ilerlemesi: {error}"))?;
    if progress.request_id != request_id {
        return Err("Aktarım ilerlemesi farklı bir dosyaya ait".to_owned());
    }
    Ok(progress)
}

fn read_encrypted_payload(
    session: &mut SecureSession,
    encrypted: &[u8],
) -> Result<Vec<u8>, String> {
    let mut payload = vec![0_u8; MAX_FRAME_SIZE];
    let length = session
        .transport
        .read_message(encrypted, &mut payload)
        .map_err(|error| format!("Şifreli mesaj doğrulanamadı: {error}"))?;
    payload.truncate(length);
    Ok(payload)
}

fn try_read_frame<T: for<'de> Deserialize<'de>>(
    stream: &mut TcpStream,
    buffer: &mut Vec<u8>,
) -> Result<Option<T>, String> {
    let mut incoming = [0_u8; 8 * 1024];
    loop {
        match stream.read(&mut incoming) {
            Ok(0) => return Err("Güvenli oturum kapandı".to_owned()),
            Ok(length) => buffer.extend_from_slice(&incoming[..length]),
            Err(error)
                if error.kind() == std::io::ErrorKind::WouldBlock
                    || error.kind() == std::io::ErrorKind::TimedOut =>
            {
                break
            }
            Err(error) => return Err(error.to_string()),
        }
    }
    if buffer.len() < 4 {
        return Ok(None);
    }
    let length = u32::from_be_bytes([buffer[0], buffer[1], buffer[2], buffer[3]]) as usize;
    if length > MAX_FRAME_SIZE {
        return Err("Ağ mesajı çok büyük".to_owned());
    }
    if buffer.len() < length + 4 {
        return Ok(None);
    }
    let payload = buffer[4..length + 4].to_vec();
    buffer.drain(..length + 4);
    serde_json::from_slice(&payload)
        .map(Some)
        .map_err(|error| error.to_string())
}

fn write_bytes(stream: &mut TcpStream, payload: &[u8]) -> Result<(), String> {
    if payload.len() > MAX_FRAME_SIZE {
        return Err("Ağ mesajı çok büyük".to_owned());
    }
    stream
        .write_all(&(payload.len() as u32).to_be_bytes())
        .and_then(|_| stream.write_all(payload))
        .map_err(|error| error.to_string())
}

fn validate_device_id(value: &str) -> Result<(), String> {
    if value.is_empty() || value.len() > 128 {
        return Err("Geçersiz cihaz kimliği".to_owned());
    }
    if !value
        .chars()
        .all(|character| character.is_ascii_alphanumeric() || matches!(character, '-' | '_' | '.'))
    {
        return Err("Geçersiz cihaz kimliği".to_owned());
    }
    Ok(())
}

fn validate_device_name(value: &str) -> Result<(), String> {
    if value.is_empty() || value.len() > 128 || value.chars().any(char::is_control) {
        return Err("Geçersiz cihaz adı".to_owned());
    }
    Ok(())
}

fn validate_file_name(value: &str) -> Result<(), String> {
    if value.is_empty() || value.len() > 255 || value == "." || value == ".." {
        return Err("Geçersiz dosya adı".to_owned());
    }
    if value.contains('/') || value.contains('\\') || value.chars().any(char::is_control) {
        return Err("Dosya yolu içeren dosya adı reddedildi".to_owned());
    }
    Ok(())
}

fn create_new_output(destination_path: &str) -> Result<File, String> {
    OpenOptions::new()
        .write(true)
        .create_new(true)
        .open(destination_path)
        .map_err(|error| error.to_string())
}

fn transfer_file_name(source_file_name: &str) -> String {
    let normalized = source_file_name
        .strip_prefix("ports-share-")
        .unwrap_or(source_file_name);
    if normalized.starts_with("portS-") {
        normalized.to_owned()
    } else {
        format!("portS-{normalized}")
    }
}

fn is_allowed_local_peer(address: IpAddr) -> bool {
    match address {
        IpAddr::V4(address) => {
            address.is_loopback() || address.is_private() || address.is_link_local()
        }
        IpAddr::V6(address) => address.is_loopback() || address.is_unique_local(),
    }
}

fn read_frame<T: for<'de> Deserialize<'de>>(stream: &mut TcpStream) -> Result<T, String> {
    let mut length = [0_u8; 4];
    stream
        .read_exact(&mut length)
        .map_err(|error| error.to_string())?;
    let length = u32::from_be_bytes(length) as usize;
    if length > MAX_FRAME_SIZE {
        return Err("Ağ mesajı çok büyük".to_owned());
    }
    let mut payload = vec![0; length];
    stream
        .read_exact(&mut payload)
        .map_err(|error| error.to_string())?;
    serde_json::from_slice(&payload).map_err(|error| error.to_string())
}

fn security_code(hash: &[u8]) -> String {
    hash.iter()
        .take(6)
        .map(|byte| format!("{byte:02X}"))
        .collect::<Vec<_>>()
        .join("-")
}

fn unique_id() -> String {
    SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .map(|duration| duration.as_nanos().to_string())
        .unwrap_or_else(|_| "0".to_owned())
}

/// Searches the local network for Transfer services for a bounded duration.
///
/// Only services that advertise both a device id and the supported protocol
/// version are returned. Discovery metadata is not trusted for authorization.
pub fn discover_devices(timeout_ms: u32) -> Result<Vec<DiscoveredDevice>, String> {
    let daemon = ServiceDaemon::new().map_err(|error| error.to_string())?;
    let receiver = daemon
        .browse(crate::SERVICE_TYPE)
        .map_err(|error| error.to_string())?;
    let deadline = Instant::now() + Duration::from_millis(timeout_ms.max(100) as u64);
    let mut devices = BTreeMap::new();

    loop {
        let remaining = deadline.saturating_duration_since(Instant::now());
        if remaining.is_zero() {
            break;
        }

        let event = match receiver.recv_timeout(remaining) {
            Ok(event) => event,
            Err(_) => break,
        };

        let ServiceEvent::ServiceResolved(service) = event else {
            continue;
        };

        let Some(device_id) = service.get_property_val_str("id") else {
            continue;
        };
        let Some(protocol_version) = service.get_property_val_str("v") else {
            continue;
        };
        if protocol_version != crate::PROTOCOL_VERSION {
            continue;
        }

        // A link-local IPv6 address can contain an interface suffix such as
        // `%wlan0`, which is not a portable TCP endpoint for this app. For a
        // same-Wi-Fi transfer, prefer a usable IPv4 address and skip services
        // that do not expose one.
        let address = service
            .get_addresses_v4()
            .iter()
            .filter(|address| {
                !address.is_loopback() && !address.is_unspecified() && !address.is_link_local()
            })
            .max_by_key(|address| is_private_ipv4(address))
            .map(ToString::to_string);
        let Some(address) = address else {
            continue;
        };
        let name = mdns_sd::instance_name_unescaped(service.get_fullname());
        let platform = service
            .get_property_val_str("platform")
            .unwrap_or("Bilinmeyen cihaz")
            .to_owned();
        let device = DiscoveredDevice {
            name,
            platform,
            address,
            port: service.get_port(),
            device_id: device_id.to_owned(),
            protocol_version: protocol_version.to_owned(),
        };
        devices.insert(device.device_id.clone(), device);
    }

    let _ = daemon.shutdown();
    Ok(devices.into_values().collect())
}

fn is_private_ipv4(address: &Ipv4Addr) -> u8 {
    let [first, second, ..] = address.octets();
    u8::from(
        first == 10
            || (first == 172 && (16..=31).contains(&second))
            || (first == 192 && second == 168),
    )
}

#[cfg(test)]
mod tests {
    use std::net::{IpAddr, Ipv4Addr, Ipv6Addr};

    use super::{
        create_new_output, is_allowed_local_peer, unique_id, validate_device_id, validate_file_name,
    };

    #[test]
    fn accepts_bounded_identifiers_and_file_names() {
        assert!(validate_device_id("phone-01").is_ok());
        assert!(validate_file_name("photo.jpg").is_ok());
    }

    #[test]
    fn rejects_path_traversal_and_unsafe_identifiers() {
        assert!(validate_file_name("../secret.txt").is_err());
        assert!(validate_file_name("folder\\secret.txt").is_err());
        assert!(validate_file_name("\nsecret.txt").is_err());
        assert!(validate_device_id("device id").is_err());
    }

    #[test]
    fn does_not_overwrite_existing_output() {
        let path = std::env::temp_dir().join(format!("ports-existing-{}", unique_id()));
        std::fs::write(&path, b"original").expect("test file should be created");

        let result = create_new_output(path.to_str().expect("temporary path should be valid"));

        assert!(result.is_err());
        assert_eq!(
            std::fs::read(&path).expect("test file should remain"),
            b"original"
        );
        std::fs::remove_file(path).expect("test file should be removed");
    }

    #[test]
    fn accepts_only_local_network_peers() {
        assert!(is_allowed_local_peer(IpAddr::V4(Ipv4Addr::new(
            192, 168, 1, 10,
        ))));
        assert!(is_allowed_local_peer(IpAddr::V4(Ipv4Addr::LOCALHOST)));
        assert!(is_allowed_local_peer(IpAddr::V6(Ipv6Addr::LOCALHOST)));
        assert!(is_allowed_local_peer(IpAddr::V6(Ipv6Addr::new(
            0xfd00, 0, 0, 0, 0, 0, 0, 1,
        ))));
        assert!(!is_allowed_local_peer(IpAddr::V4(Ipv4Addr::new(
            8, 8, 8, 8
        ))));
        assert!(!is_allowed_local_peer(IpAddr::V6(Ipv6Addr::new(
            0x2001, 0x4860, 0x4860, 0, 0, 0, 0, 0x8888,
        ))));
    }
}
