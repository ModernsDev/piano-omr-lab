use axum::{
    extract::State,
    http::{header, HeaderValue, StatusCode},
    routing::{get, post},
    Json, Router,
};
use serde::{Deserialize, Serialize};
use std::{path::PathBuf, process::Stdio, sync::Arc};
use tokio::{fs, process::Command, sync::Mutex};
use tower_http::{services::ServeDir, set_header::SetResponseHeaderLayer};

#[derive(Clone)]
struct AppState {
    root: PathBuf,
    recognition: Arc<Mutex<()>>,
}

#[derive(Serialize, Deserialize)]
struct Status {
    state: String,
    message: String,
}

impl Status {
    fn new(state: &str, message: impl Into<String>) -> Self {
        Self {
            state: state.into(),
            message: message.into(),
        }
    }
}

type ApiResult = Result<Json<Status>, (StatusCode, Json<Status>)>;

fn internal_error(error: impl std::fmt::Display) -> (StatusCode, Json<Status>) {
    (
        StatusCode::INTERNAL_SERVER_ERROR,
        Json(Status::new("error", error.to_string())),
    )
}

async fn save_status(state: &AppState, status: &Status) -> std::io::Result<()> {
    let temporary = state.root.join("data/status.json.tmp");
    fs::write(&temporary, serde_json::to_vec_pretty(status)?).await?;
    fs::rename(temporary, state.root.join("data/status.json")).await
}

async fn status(State(state): State<AppState>) -> ApiResult {
    match fs::read(state.root.join("data/status.json")).await {
        Ok(bytes) => serde_json::from_slice(&bytes)
            .map(Json)
            .map_err(internal_error),
        Err(error) if error.kind() == std::io::ErrorKind::NotFound => Ok(Json(Status::new(
            "pending",
            "尚未识别，请开始识别示例曲谱。",
        ))),
        Err(error) => Err(internal_error(error)),
    }
}

async fn recognize(State(state): State<AppState>) -> ApiResult {
    let guard = state.recognition.clone().try_lock_owned().map_err(|_| {
        (
            StatusCode::CONFLICT,
            Json(Status::new("running", "识别正在进行，请等待完成。")),
        )
    })?;
    let running = Status::new("running", "正在识别 PDF，处理进度见识别日志。");
    save_status(&state, &running)
        .await
        .map_err(internal_error)?;
    tokio::spawn(async move {
        let _guard = guard;
        let result = run_recognition(&state).await;
        let completed = match result {
            Ok(()) => Status::new("ready", "识别完成，可以查看还原曲谱并播放。"),
            Err(error) => Status::new("error", format!("识别失败：{error}。请查看识别日志。")),
        };
        if let Err(error) = save_status(&state, &completed).await {
            eprintln!("无法保存识别状态：{error}");
        }
    });
    Ok(Json(running))
}

async fn run_recognition(state: &AppState) -> Result<(), String> {
    let log = std::fs::File::create(state.root.join("data/recognition.log"))
        .map_err(|error| format!("创建日志失败：{error}"))?;
    let stderr = log.try_clone().map_err(|error| error.to_string())?;
    let exit = Command::new("bash")
        .arg(state.root.join("tools/recognize.sh"))
        .current_dir(&state.root)
        .stdin(Stdio::null())
        .stdout(Stdio::from(log))
        .stderr(Stdio::from(stderr))
        .kill_on_drop(true)
        .status()
        .await
        .map_err(|error| format!("启动识别程序失败：{error}"))?;
    if !exit.success() {
        return Err(format!("识别程序退出状态 {exit}"));
    }
    let score = fs::metadata(state.root.join("data/score.musicxml"))
        .await
        .map_err(|error| format!("未找到生成的 MusicXML：{error}"))?;
    if !score.is_file() || score.len() == 0 {
        return Err("生成的 MusicXML 为空或不是文件".into());
    }
    Ok(())
}

#[tokio::main]
async fn main() -> Result<(), Box<dyn std::error::Error>> {
    let root = PathBuf::from(env!("CARGO_MANIFEST_DIR"));
    fs::create_dir_all(root.join("data")).await?;
    let state = AppState {
        root: root.clone(),
        recognition: Arc::new(Mutex::new(())),
    };
    // A previous process may have stopped halfway through recognition.
    if let Ok(bytes) = fs::read(root.join("data/status.json")).await {
        if let Ok(previous) = serde_json::from_slice::<Status>(&bytes) {
            if previous.state == "running" {
                save_status(
                    &state,
                    &Status::new("error", "上次识别被中断，请重新开始识别。"),
                )
                .await?;
            }
        }
    }
    let app = Router::new()
        .route(
            "/api/health",
            get(|| async { Json(serde_json::json!({ "ok": true })) }),
        )
        .route("/api/status", get(status))
        .route("/api/recognize", post(recognize))
        .nest_service("/data", ServeDir::new(root.join("data")))
        .fallback_service(ServeDir::new(root.join("static")))
        .layer(SetResponseHeaderLayer::overriding(
            header::CACHE_CONTROL,
            HeaderValue::from_static("no-store"),
        ))
        .with_state(state);
    let listener = tokio::net::TcpListener::bind("127.0.0.1:8765").await?;
    println!("Piano OMR Lab: http://127.0.0.1:8765");
    axum::serve(listener, app).await?;
    Ok(())
}
