// Active group: agents that are working/blocked/done-unseen (or focused) stay together at the top,
// in the order they joined; status flaps and clicks never reorder them. Usage: group::update(cfg, model)
use crate::config::Config;
use crate::model::Model;
use std::time::{SystemTime, UNIX_EPOCH};

/// Pane ids in the active group, in join order. Persisted in `active_group_file` (id joined last_active).
pub fn update(cfg: &Config, model: &Model) -> Vec<String> {
    let now = SystemTime::now().duration_since(UNIX_EPOCH).map(|d| d.as_secs() as i64).unwrap_or(0);
    let hold = cfg.num("active_group_min", 10) * 60;
    let file = cfg.path("active_group_file");
    let mut rows: Vec<(String, i64, i64)> = std::fs::read_to_string(&file)
        .unwrap_or_default()
        .lines()
        .filter_map(|l| {
            let mut it = l.split_whitespace();
            Some((it.next()?.to_string(), it.next()?.parse().ok()?, it.next()?.parse().ok()?))
        })
        .collect();
    let before = rows.clone();
    let here = model.workspaces.iter().find(|w| w.focused).and_then(|w| w.active_tab_id.as_deref()).and_then(|t| model.tab_pane(t)).map(|p| p.id.clone());
    // oldest change first, so agents that start together keep the order they changed in
    let mut agents: Vec<&crate::model::Pane> = model.panes.iter().filter(|p| p.agent.is_some()).collect();
    agents.sort_by_key(|p| p.seq);
    for p in agents {
        let live = matches!(p.status.as_str(), "working" | "blocked" | "done") || here.as_deref() == Some(p.id.as_str());
        match rows.iter_mut().find(|r| r.0 == p.id) {
            Some(r) if live => r.2 = now,
            None if live => rows.push((p.id.clone(), now, now)),
            _ => {}
        }
    }
    rows.retain(|r| now - r.2 <= hold && model.panes.iter().any(|p| p.id == r.0 && p.agent.is_some()));
    if rows != before {
        if let Some(dir) = std::path::Path::new(&file).parent() {
            let _ = std::fs::create_dir_all(dir);
        }
        let text: String = rows.iter().map(|r| format!("{} {} {}\n", r.0, r.1, r.2)).collect();
        let _ = std::fs::write(&file, text);
    }
    rows.into_iter().map(|r| r.0).collect()
}
