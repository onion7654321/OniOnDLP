#![cfg_attr(windows, windows_subsystem = "windows")]

use oniondlp_core::{links, media, storage, tool_updates};
use serde_json::{Value, json};
use std::{
    io::{self, BufRead, Write},
    path::Path,
    sync::mpsc,
    thread,
};

fn emit(event: Value) {
    let mut stdout = io::stdout().lock();
    if serde_json::to_writer(&mut stdout, &event).is_ok() {
        let _ = stdout.write_all(b"\n");
        let _ = stdout.flush();
    }
}

fn dispatch(request: Value, controls: mpsc::Receiver<String>) -> storage::Result<Value> {
    let settings = storage::settings();
    let field = |key| request[key].as_str().ok_or("Missing text field.");
    Ok(match field("action")? {
        "settings" => settings,
        "save_settings" => storage::save_settings(&request["settings"])?,
        "tools" => media::tool_status(&settings),
        "tool_versions" => media::tool_versions(&settings),
        "tool_update_root" => json!(tool_updates::root()),
        "activate_tools" => {
            let ids: Vec<String> = serde_json::from_value(request["ids"].clone())?;
            json!(tool_updates::activate(&ids, &settings)?)
        }

        "links" => json!(links::extract(field("text")?)),
        "probe" => media::probe(field("url")?, &settings, &controls)?,
        "download" => media::download(
            &mut serde_json::from_value(request["job"].clone())?,
            &settings,
            &controls,
            &mut emit,
        )?,
        "discard" => {
            media::discard(Path::new(field("folder")?), field("id")?)?;
            if request["cancelled"] == true {
                storage::finish_history(
                    field("id")?,
                    &json!({"status":"Cancelled",
                    "error":"", "files":request["files"], "log":""}),
                )?;
            }
            Value::Null
        }
        "history" => json!(storage::history_rows(
            request["offset"].as_u64().unwrap_or(0)
        )?),
        "remove_history" => {
            storage::remove_history(request["id"].as_str())?;
            Value::Null
        }
        _ => return Err("Unknown core operation.".into()),
    })
}

fn main() {
    let (commands, controls) = mpsc::channel();
    let (input, request) = mpsc::sync_channel(1);
    thread::spawn(move || {
        let mut lines = io::stdin().lock().lines();
        let first = lines.next().transpose();
        if input.send(first).is_ok() {
            for line in lines.map_while(std::result::Result::ok) {
                if commands.send(line).is_err() {
                    break;
                }
            }
        }
    });
    let result = (|| -> storage::Result<Value> {
        let line = request.recv()??.ok_or("Missing request.")?;
        dispatch(serde_json::from_str(&line)?, controls)
    })();
    match result {
        Ok(data) => emit(json!({"event":"result", "data":data})),
        Err(error) => {
            emit(json!({"event":"error", "message":error.to_string()}));
            std::process::exit(1);
        }
    }
}
