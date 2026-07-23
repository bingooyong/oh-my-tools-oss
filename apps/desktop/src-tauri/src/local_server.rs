//! Loopback-only static file server (phase 4).
//! Bind 127.0.0.1:0 only; Host allowlist; path traversal deny; no privileged API.

use std::fs;
use std::io::{Read, Write};
use std::net::{IpAddr, Ipv4Addr, SocketAddr, TcpListener, TcpStream};
use std::path::{Component, Path, PathBuf};
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::Arc;
use std::thread;
use std::time::Duration;

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct ServerConfig {
    pub root: PathBuf,
    pub bind: SocketAddr,
}

#[derive(Debug, PartialEq, Eq)]
pub enum ServerError {
    NonLoopback,
    PathTraversal,
    NotFound,
    Io(String),
}

pub fn loopback_ephemeral() -> SocketAddr {
    SocketAddr::new(IpAddr::V4(Ipv4Addr::LOCALHOST), 0)
}

pub fn assert_loopback(addr: SocketAddr) -> Result<(), ServerError> {
    if addr.ip().is_loopback() {
        Ok(())
    } else {
        Err(ServerError::NonLoopback)
    }
}

/// Resolve a URL path under root; deny traversal.
pub fn resolve_static_path(root: &Path, request_path: &str) -> Result<PathBuf, ServerError> {
    let trimmed = request_path.trim_start_matches('/');
    if trimmed.is_empty() {
        return Ok(root.join("index.html"));
    }
    let rel = Path::new(trimmed);
    for c in rel.components() {
        match c {
            Component::ParentDir | Component::RootDir | Component::Prefix(_) => {
                return Err(ServerError::PathTraversal);
            }
            _ => {}
        }
    }
    let joined = root.join(rel);
    if joined
        .components()
        .any(|c| matches!(c, Component::ParentDir))
    {
        return Err(ServerError::PathTraversal);
    }
    Ok(joined)
}

pub fn host_allowed(host: &str) -> bool {
    let h = host.split(':').next().unwrap_or(host).to_ascii_lowercase();
    h == "127.0.0.1" || h == "localhost" || h == "[::1]" || h == "::1"
}

/// Running handle for loopback static server.
pub struct LocalStaticServer {
    pub addr: SocketAddr,
    shutdown: Arc<AtomicBool>,
    join: Option<thread::JoinHandle<()>>,
}

impl LocalStaticServer {
    pub fn start(root: PathBuf) -> Result<Self, ServerError> {
        let bind = loopback_ephemeral();
        assert_loopback(bind)?;
        let listener = TcpListener::bind(bind).map_err(|e| ServerError::Io(e.to_string()))?;
        listener
            .set_nonblocking(true)
            .map_err(|e| ServerError::Io(e.to_string()))?;
        let addr = listener
            .local_addr()
            .map_err(|e| ServerError::Io(e.to_string()))?;
        assert_loopback(addr)?;

        let shutdown = Arc::new(AtomicBool::new(false));
        let flag = shutdown.clone();
        let join = thread::spawn(move || {
            while !flag.load(Ordering::SeqCst) {
                match listener.accept() {
                    Ok((stream, _)) => {
                        let root = root.clone();
                        let _ = thread::spawn(move || {
                            let _ = handle_client(stream, &root);
                        });
                    }
                    Err(ref e) if e.kind() == std::io::ErrorKind::WouldBlock => {
                        thread::sleep(Duration::from_millis(20));
                    }
                    Err(_) => break,
                }
            }
        });

        Ok(Self {
            addr,
            shutdown,
            join: Some(join),
        })
    }

    pub fn url(&self) -> String {
        format!("http://127.0.0.1:{}", self.addr.port())
    }

    pub fn stop(mut self) {
        self.shutdown.store(true, Ordering::SeqCst);
        if let Some(j) = self.join.take() {
            let _ = j.join();
        }
    }
}

fn handle_client(mut stream: TcpStream, root: &Path) -> Result<(), ServerError> {
    let _ = stream.set_read_timeout(Some(Duration::from_secs(2)));
    let mut buf = [0u8; 4096];
    let n = stream.read(&mut buf).map_err(|e| ServerError::Io(e.to_string()))?;
    let req = String::from_utf8_lossy(&buf[..n]);
    let mut lines = req.lines();
    let request_line = lines.next().unwrap_or("");
    let mut host = String::new();
    for line in lines {
        if line.is_empty() {
            break;
        }
        if let Some(v) = line.strip_prefix("Host:") {
            host = v.trim().to_string();
        }
    }
    if !host.is_empty() && !host_allowed(&host) {
        write_response(&mut stream, 403, "text/plain", b"forbidden host");
        return Ok(());
    }

    let mut parts = request_line.split_whitespace();
    let method = parts.next().unwrap_or("");
    let path = parts.next().unwrap_or("/");
    if method != "GET" && method != "HEAD" {
        write_response(&mut stream, 405, "text/plain", b"method not allowed");
        return Ok(());
    }

    // No privileged API surface — only static files.
    if path.starts_with("/api") {
        write_response(&mut stream, 404, "text/plain", b"not found");
        return Ok(());
    }

    let file_path = match resolve_static_path(root, path) {
        Ok(p) => p,
        Err(ServerError::PathTraversal) => {
            write_response(&mut stream, 400, "text/plain", b"bad path");
            return Ok(());
        }
        Err(e) => return Err(e),
    };

    match fs::read(&file_path) {
        Ok(body) => {
            if method == "HEAD" {
                write_response(&mut stream, 200, guess_mime(&file_path), &[]);
            } else {
                write_response(&mut stream, 200, guess_mime(&file_path), &body);
            }
        }
        Err(_) => write_response(&mut stream, 404, "text/plain", b"not found"),
    }
    Ok(())
}

fn guess_mime(path: &Path) -> &'static str {
    match path.extension().and_then(|s| s.to_str()).unwrap_or("") {
        "html" | "htm" => "text/html; charset=utf-8",
        "js" => "application/javascript",
        "css" => "text/css",
        "json" => "application/json",
        "svg" => "image/svg+xml",
        "png" => "image/png",
        _ => "application/octet-stream",
    }
}

fn write_response(stream: &mut TcpStream, status: u16, content_type: &str, body: &[u8]) {
    let reason = match status {
        200 => "OK",
        400 => "Bad Request",
        403 => "Forbidden",
        404 => "Not Found",
        405 => "Method Not Allowed",
        _ => "Error",
    };
    let header = format!(
        "HTTP/1.1 {status} {reason}\r\nContent-Type: {content_type}\r\nContent-Length: {}\r\nConnection: close\r\nX-Content-Type-Options: nosniff\r\n\r\n",
        body.len()
    );
    let _ = stream.write_all(header.as_bytes());
    if !body.is_empty() {
        let _ = stream.write_all(body);
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::io::Write as _;
    use std::net::{IpAddr, Ipv4Addr, SocketAddr};

    #[test]
    fn only_loopback() {
        assert!(assert_loopback(loopback_ephemeral()).is_ok());
        let bad = SocketAddr::new(IpAddr::V4(Ipv4Addr::new(0, 0, 0, 0)), 8080);
        assert_eq!(assert_loopback(bad), Err(ServerError::NonLoopback));
    }

    #[test]
    fn path_traversal_denied() {
        let root = Path::new("/tmp/tooldock-static");
        assert_eq!(
            resolve_static_path(root, "../etc/passwd"),
            Err(ServerError::PathTraversal)
        );
        assert_eq!(
            resolve_static_path(root, "foo/../../secret"),
            Err(ServerError::PathTraversal)
        );
    }

    #[test]
    fn host_allowlist() {
        assert!(host_allowed("127.0.0.1:1234"));
        assert!(host_allowed("localhost"));
        assert!(!host_allowed("evil.example"));
        assert!(!host_allowed("192.168.1.1"));
    }

    #[test]
    fn serves_index_on_loopback() {
        let dir = std::env::temp_dir().join(format!("tooldock-static-{}", std::process::id()));
        let _ = fs::create_dir_all(&dir);
        fs::write(dir.join("index.html"), b"<html>ok</html>").unwrap();

        let server = LocalStaticServer::start(dir.clone()).expect("start");
        let url_path = "/";
        let addr = server.addr;

        let mut stream = TcpStream::connect(addr).unwrap();
        let req = format!(
            "GET {url_path} HTTP/1.1\r\nHost: 127.0.0.1:{}\r\nConnection: close\r\n\r\n",
            addr.port()
        );
        stream.write_all(req.as_bytes()).unwrap();
        let mut resp = String::new();
        stream.read_to_string(&mut resp).unwrap();
        assert!(resp.contains("200 OK"), "{resp}");
        assert!(resp.contains("<html>ok</html>"), "{resp}");

        // traversal request
        let mut stream = TcpStream::connect(addr).unwrap();
        let req = format!(
            "GET /../secret HTTP/1.1\r\nHost: 127.0.0.1:{}\r\nConnection: close\r\n\r\n",
            addr.port()
        );
        stream.write_all(req.as_bytes()).unwrap();
        let mut resp = String::new();
        stream.read_to_string(&mut resp).unwrap();
        assert!(resp.contains("400") || resp.contains("404") || resp.contains("bad path"), "{resp}");

        // non-allowlisted host
        let mut stream = TcpStream::connect(addr).unwrap();
        let req = format!(
            "GET / HTTP/1.1\r\nHost: evil.example\r\nConnection: close\r\n\r\n"
        );
        stream.write_all(req.as_bytes()).unwrap();
        let mut resp = String::new();
        stream.read_to_string(&mut resp).unwrap();
        assert!(resp.contains("403"), "{resp}");

        server.stop();
        let _ = fs::remove_dir_all(dir);
    }
}
