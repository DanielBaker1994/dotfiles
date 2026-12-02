// herdr-pick — the prefix+w picker (herdr), Rust port of connect-herdr.sh and
// herdr-picker.mjs. Every command, string, size and colour lives in
// herdr-pick.json beside this crate.

mod ansi;
mod app;
mod config;
mod data;
mod fuzzy;
mod model;
mod newspace;
mod proc;
mod style;
mod ui;
mod worktree;

use config::Config;
use model::Model;
use std::process::exit;

fn main() {
    let args: Vec<String> = std::env::args().skip(1).collect();
    let (cfg, cfg_path) = match Config::load() {
        Ok(c) => c,
        Err(e) => {
            eprintln!("{e}");
            exit(1);
        }
    };
    match args.first().map(|s| s.as_str()) {
        // no argument = prefix+w (all); `agents` = prefix+a, same picker
        // opened on the agents-only list (^s/^a still switch out of it)
        None | Some("agents") => {
            app::install_signals();
            if let Err(e) = data::ensure_herdr(&cfg) {
                eprintln!("{e}");
                exit(1);
            }
            let mode = if args.is_empty() { "all" } else { "agents" };
            exit(app::run(cfg, mode));
        }
        Some("help") => {
            let st = style::Style::new(&cfg);
            print!("{}", data::help_text(&cfg, &st));
        }
        Some("config-check") => {
            println!("{cfg_path}");
        }
        Some("list") => {
            ensure(&cfg);
            let st = style::Style::new(&cfg);
            let mode = args.get(1).cloned().unwrap_or_else(|| "all".to_string());
            match data::list_items(&cfg, &st, &mode, "recent") {
                Ok((items, _)) => {
                    for it in items {
                        println!("{}", it.line);
                    }
                }
                Err(e) => {
                    eprintln!("{e}");
                    exit(1);
                }
            }
        }
        Some("state") => {
            ensure(&cfg);
            match data::fetch_state(&cfg) {
                Ok(v) => println!("{v}"),
                Err(e) => {
                    eprintln!("{e}");
                    exit(1);
                }
            }
        }
        Some("preview") => {
            ensure(&cfg);
            let st = style::Style::new(&cfg);
            let model = model_of(&cfg);
            let item = data::item_from_line(args.get(1).map(|s| s.as_str()).unwrap_or(""));
            print!("{}", data::preview_for(&cfg, &st, &model, &item));
        }
        Some("label") => {
            ensure(&cfg);
            let st = style::Style::new(&cfg);
            let model = model_of(&cfg);
            let item = data::item_from_line(args.get(1).map(|s| s.as_str()).unwrap_or(""));
            print!("{}", data::label_for(&cfg, &st, &model, &item));
        }
        Some("kill") => {
            ensure(&cfg);
            let item = data::item_from_line(args.get(1).map(|s| s.as_str()).unwrap_or(""));
            let _ = data::kill_item(&cfg, &item);
        }
        Some("go") => {
            ensure(&cfg);
            let _ = data::act(&cfg, args.get(1).map(|s| s.as_str()).unwrap_or(""));
        }
        Some("new") => {
            app::install_signals();
            ensure(&cfg);
            let st = style::Style::new(&cfg);
            exit(newspace::run(&cfg, &st));
        }
        Some("worktree") => {
            let Some(name) = args.get(1) else {
                eprintln!("usage: herdr-pick worktree NAME [REPO...]");
                exit(2);
            };
            let cwd = std::env::current_dir().map(|p| p.to_string_lossy().to_string()).unwrap_or_default();
            match worktree::create(&cfg, name, &args[2..], &cwd, false) {
                Ok(dest) => println!("{dest}"),
                Err(e) => {
                    eprintln!("worktree: {e}");
                    exit(1);
                }
            }
        }
        Some(_) => {
            eprintln!("{}", cfg.text("usage"));
            exit(2);
        }
    }
}

fn ensure(cfg: &Config) {
    if let Err(e) = data::ensure_herdr(cfg) {
        eprintln!("{e}");
        exit(1);
    }
}

fn model_of(cfg: &Config) -> Model {
    data::fetch_state(cfg)
        .map(|v| Model::build(&v))
        .unwrap_or_default()
}
