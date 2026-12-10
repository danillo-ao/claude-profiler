// Sem janela de console no Windows em builds de release.
#![cfg_attr(not(debug_assertions), windows_subsystem = "windows")]

use std::io::Write;
use std::process::{ChildStdin, Command, Stdio};
use std::sync::Mutex;

// A GUI não reimplementa nada: só chama o claude-profiler instalado em
// ~/.claude-profiler (no Windows, dentro do WSL). Caminhos do Windows
// (C:\...) vindos dos seletores de arquivo viram /mnt/c/... antes da chamada.
// "__json" devolve o profiles.json cru, para a lista de perfis; "__icon <arquivo>"
// devolve a imagem em base64 (.icns vira PNG, que o webview não sabe exibir).
const SCRIPT: &str = r#"
exec 2>&1
PATH="/opt/homebrew/bin:/usr/local/bin:$PATH"
for a; do case $a in [A-Za-z]:\\*) a=$(wslpath -u "$a") ;; esac; set -- "$@" "$a"; shift; done
cp="$HOME/.claude-profiler/claude-profiler"
[ -x "$cp" ] || { echo "claude-profiler não está instalado. Rode o install.sh (veja o README)."; exit 127; }
case $1 in
  __json) cat "$HOME/.claude-profiler/profiles.json" ;;
  __icon)
    f=$2; [ -f "$f" ] || exit 1
    case $f in *.icns) t=$(mktemp) && sips -s format png "$f" --out "$t" >/dev/null && f=$t ;; esac
    base64 < "$f" | tr -d '\n'; [ -z "${t:-}" ] || rm -f "$t" ;;
  *) exec "$cp" "$@" ;;
esac
"#;

/// stdin do `redirect` em andamento: fechá-lo equivale ao Enter que o CLI espera.
struct RedirectStdin(Mutex<Option<ChildStdin>>);

#[derive(serde::Serialize)]
struct Output {
    ok: bool,
    output: String,
}

fn shell() -> Command {
    #[cfg(windows)]
    {
        use std::os::windows::process::CommandExt;
        let mut c = Command::new("wsl.exe");
        c.args(["-e", "bash"]).creation_flags(0x0800_0000); // CREATE_NO_WINDOW
        c
    }
    #[cfg(not(windows))]
    Command::new("/bin/bash")
}

#[tauri::command(async)]
fn run(args: Vec<String>, redirect: tauri::State<RedirectStdin>) -> Result<Output, String> {
    let interactive = args.first().is_some_and(|a| a == "redirect");
    let mut child = shell()
        .arg("-c")
        .arg(SCRIPT)
        .arg("claude-profiler")
        .args(&args)
        // Sem stdin, qualquer pergunta [s/N] do CLI recebe "não" em vez de travar.
        .stdin(if interactive { Stdio::piped() } else { Stdio::null() })
        .stdout(Stdio::piped())
        .spawn()
        .map_err(|e| format!("Não foi possível executar o claude-profiler: {e}"))?;
    if interactive {
        *redirect.0.lock().unwrap() = child.stdin.take();
    }
    let out = child.wait_with_output().map_err(|e| e.to_string())?;
    Ok(Output {
        ok: out.status.success(),
        output: String::from_utf8_lossy(&out.stdout).into_owned(),
    })
}

#[tauri::command]
fn finish_redirect(redirect: tauri::State<RedirectStdin>) {
    if let Some(mut stdin) = redirect.0.lock().unwrap().take() {
        let _ = stdin.write_all(b"\n");
    }
}

fn main() {
    tauri::Builder::default()
        .plugin(tauri_plugin_dialog::init())
        .manage(RedirectStdin(Mutex::new(None)))
        .invoke_handler(tauri::generate_handler![run, finish_redirect])
        .run(tauri::generate_context!())
        .expect("erro ao iniciar o Claude Profiler");
}
