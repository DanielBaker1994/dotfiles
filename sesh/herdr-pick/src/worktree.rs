// Twigly worktrees for a ticket, via Twigly's twigly-wt.sh (settings: herdr-pick.json "worktree").
//
//   herdr-pick worktree PAY-1234 bansho twigly     (prints the ticket folder)
//
//   ~/jira/PAY-1234/
//   ├── bansho/    worktree of ~/.config/bansho, branch PAY-1234
//   └── twigly/    worktree of ~/twigly,         branch PAY-1234
//
// No repos = the repo of `cwd`. A REPO is a path or a name zoxide knows.

use crate::config::Config;
use std::path::Path;
use std::process::{Command, Stdio};

fn git(dir: &str, args: &[&str]) -> Option<String> {
    let o = Command::new("git").arg("-C").arg(dir).args(args).stderr(Stdio::null()).output().ok()?;
    o.status.success().then(|| String::from_utf8_lossy(&o.stdout).trim().to_string())
}

fn resolve(cfg: &Config, repo: &str) -> Result<String, String> {
    let p = cfg.expand_path(repo);
    if Path::new(&p).is_dir() {
        return Ok(p);
    }
    let o = Command::new(&cfg.bins.zoxide).args(["query", repo]).output().map_err(|e| e.to_string())?;
    if !o.status.success() {
        return Err(format!("{repo}: not a folder or a name zoxide knows"));
    }
    Ok(String::from_utf8_lossy(&o.stdout).trim().to_string())
}

/// Make the worktrees and return the ticket folder. `quiet` captures Twigly's output
/// (prefix+n popup) instead of streaming it to stderr (CLI).
pub fn create(cfg: &Config, name: &str, repos: &[String], cwd: &str, quiet: bool) -> Result<String, String> {
    let script = cfg.expand_path(&cfg.worktree.twigly_script);
    if !Path::new(&script).is_file() {
        return Err(format!("no Twigly script at {script} (set worktree.twigly_script)"));
    }
    let dest = format!("{}/{name}", cfg.expand_path(&cfg.worktree.base));
    let wanted = if repos.is_empty() { vec![cwd.to_string()] } else { repos.to_vec() };
    let mut args = vec!["create".to_string(), format!("--name={name}"), format!("--dest={dest}")];
    for r in &wanted {
        let dir = resolve(cfg, r)?;
        let root = git(&dir, &["rev-parse", "--show-toplevel"]).ok_or(format!("{dir}: not a git repo"))?;
        // branch only on origin: make it local so Twigly checks it out instead of branching off main
        if git(&root, &["show-ref", "-q", "--verify", &format!("refs/heads/{name}")]).is_none()
            && git(&root, &["fetch", "-q", "origin", name]).is_some()
        {
            git(&root, &["branch", "-q", "--track", name, &format!("origin/{name}")]);
        }
        args.push(format!("--root={root}"));
    }
    let mut cmd = Command::new(&script);
    cmd.args(&args).stdin(Stdio::null());
    if quiet {
        let o = cmd.output().map_err(|e| format!("{script}: {e}"))?;
        if !o.status.success() {
            let log = String::from_utf8_lossy(&o.stdout).to_string() + &String::from_utf8_lossy(&o.stderr);
            return Err(log.trim().to_string());
        }
    } else {
        let st = cmd.stdout(Stdio::from(std::io::stderr())).status().map_err(|e| format!("{script}: {e}"))?;
        if !st.success() {
            return Err(format!("Twigly exited with {st}"));
        }
    }
    Ok(dest)
}
