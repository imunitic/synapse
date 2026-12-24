//! What the clients that subscribe to the brain are told, and when the command behind it is started
//! and ended. The same cases as the Node host's `brain.test.ts`.

mod support;

use serde_json::{json, Value};
use std::collections::HashSet;
use std::sync::atomic::{AtomicBool, AtomicI64, Ordering};
use std::sync::{Arc, Mutex};
use std::time::{Duration, Instant};
use synapse_desktop_host::brain::{BrainFollower, BrainLog, BrainOptions};
use tokio::io::{AsyncWriteExt, DuplexStream};

/// 2026-01-31T15:00:00.700Z.
const START: i64 = 1_769_871_600_700;

fn event(id: &str) -> Value {
    let text = include_str!("../../shared/examples/_brain-event.json");
    let mut event: Value = serde_json::from_str(text).unwrap();
    event["id"] = json!(id);
    event
}

fn line(id: &str) -> String {
    format!("{}\n", event(id))
}

fn began() -> Value {
    json!({ "began": true })
}

/// A command that does what the test tells it.
struct Child {
    since: String,
    at: Instant,
    /// What it prints; none once it has ended.
    output: Option<DuplexStream>,
    killed: Arc<AtomicBool>,
}

struct Kill(Arc<AtomicBool>);

impl Drop for Kill {
    fn drop(&mut self) {
        self.0.store(true, Ordering::SeqCst);
    }
}

struct Rig {
    follower: BrainFollower,
    children: Arc<Mutex<Vec<Child>>>,
    /// The times the command was to begin at, those of a failed start too.
    sinces: Arc<Mutex<Vec<String>>>,
    settings: Arc<Mutex<String>>,
    failing: Arc<AtomicBool>,
    now: Arc<AtomicI64>,
}

type Seen = Arc<Mutex<Vec<Value>>>;

fn rig(first_pause: u64, longest_pause: u64, relook: u64) -> Rig {
    let children = Arc::new(Mutex::new(Vec::new()));
    let sinces = Arc::new(Mutex::new(Vec::new()));
    let settings = Arc::new(Mutex::new("a".to_string()));
    let failing = Arc::new(AtomicBool::new(false));
    let now = Arc::new(AtomicI64::new(START));
    let (made, asked, fails) = (children.clone(), sinces.clone(), failing.clone());
    let (held, clock) = (settings.clone(), now.clone());
    let start = move |since: &str| {
        asked.lock().unwrap().push(since.to_string());
        if fails.load(Ordering::SeqCst) {
            return Err("no such program".to_string());
        }
        let (output, read) = tokio::io::duplex(4096);
        let killed = Arc::new(AtomicBool::new(false));
        made.lock().unwrap().push(Child {
            since: since.to_string(),
            at: Instant::now(),
            output: Some(output),
            killed: killed.clone(),
        });
        Ok(BrainLog {
            output: Box::new(read),
            process: Box::new(Kill(killed)),
        })
    };
    let follower = BrainFollower::new(BrainOptions {
        now: Box::new(move || clock.load(Ordering::SeqCst)),
        first_pause: Duration::from_millis(first_pause),
        longest_pause: Duration::from_millis(longest_pause),
        relook: Duration::from_millis(relook),
        ..BrainOptions::new(start, move || Ok(held.lock().unwrap().clone()))
    });
    Rig {
        follower,
        children,
        sinces,
        settings,
        failing,
        now,
    }
}

impl Rig {
    fn subscribe(&self) -> (Seen, Box<dyn FnOnce() + Send>) {
        let seen: Seen = Arc::new(Mutex::new(vec![]));
        let kept = seen.clone();
        let push = Arc::new(move |message| kept.lock().unwrap().push(message));
        (seen, self.follower.subscribe(push))
    }

    fn started(&self) -> usize {
        self.children.lock().unwrap().len()
    }

    async fn until_started(&self, count: usize) {
        until(|| self.started() >= count).await;
        assert_eq!(self.started(), count);
    }

    fn since(&self, child: usize) -> String {
        self.children.lock().unwrap()[child].since.clone()
    }

    fn killed(&self, child: usize) -> bool {
        self.children.lock().unwrap()[child]
            .killed
            .load(Ordering::SeqCst)
    }

    async fn print(&self, child: usize, text: &[u8]) {
        let mut output = self.children.lock().unwrap()[child].output.take().unwrap();
        output.write_all(text).await.unwrap();
        self.children.lock().unwrap()[child].output = Some(output);
    }

    /// The command ends by itself.
    fn end(&self, child: usize) {
        self.children.lock().unwrap()[child].output = None;
    }
}

async fn sleep(ms: u64) {
    tokio::time::sleep(Duration::from_millis(ms)).await;
}

async fn until(done: impl Fn() -> bool) {
    for _ in 0..1000 {
        if done() {
            return;
        }
        sleep(5).await;
    }
    panic!("timed out");
}

async fn until_seen(seen: &Seen, expected: &[Value]) {
    until(|| seen.lock().unwrap().len() >= expected.len()).await;
    assert_eq!(*seen.lock().unwrap(), expected);
}

#[tokio::test]
async fn one_command_runs_for_all_subscribers_from_the_first_to_the_last() {
    let r = rig(20, 100, 60_000);
    let (one, leave_one) = r.subscribe();
    r.until_started(1).await;
    let (two, leave_two) = r.subscribe();
    assert_eq!(r.since(0), "2026-01-31T15:00:00Z");
    r.print(0, line("f-00000001").as_bytes()).await;
    until_seen(&one, &[began(), event("f-00000001")]).await;
    until_seen(&two, &[began(), event("f-00000001")]).await;

    leave_one();
    assert!(!r.killed(0));
    leave_two();
    assert!(r.killed(0));
    sleep(150).await;
    assert_eq!(r.started(), 1);

    r.now.fetch_add(200_000, Ordering::SeqCst);
    let (_, leave) = r.subscribe();
    r.until_started(2).await;
    assert_eq!(r.since(1), "2026-01-31T15:03:20Z");
    leave();
}

#[tokio::test]
async fn a_line_in_pieces_is_read_and_one_that_is_no_event_is_dropped() {
    let r = rig(20, 100, 60_000);
    let (seen, _leave) = r.subscribe();
    r.until_started(1).await;
    let whole = line("f-ž");
    // Between the two bytes of the letter.
    let cut = whole.find('ž').unwrap() + 1;
    r.print(0, &whole.as_bytes()[..cut]).await;
    sleep(30).await;
    until_seen(&seen, &[began()]).await;
    r.print(0, &whole.as_bytes()[cut..]).await;
    let rest = format!(
        "{{ broken\n{{\"event\":\"used\"}}\n\n{}",
        line("f-00000002")
    );
    r.print(0, rest.as_bytes()).await;
    until_seen(&seen, &[began(), event("f-ž"), event("f-00000002")]).await;
    r.follower.stop();
}

#[tokio::test]
async fn a_command_that_ended_is_started_again_from_the_time_of_the_end_and_that_is_told() {
    let r = rig(50, 100, 60_000);
    let (seen, _leave) = r.subscribe();
    r.until_started(1).await;
    r.now.fetch_add(2000, Ordering::SeqCst);
    r.end(0);
    // The pause: what happens in it is not to be lost.
    sleep(20).await;
    r.now.fetch_add(1000, Ordering::SeqCst);
    r.until_started(2).await;
    assert_eq!(r.since(1), "2026-01-31T15:00:02Z");
    r.print(1, line("f-00000001").as_bytes()).await;
    until_seen(&seen, &[began(), began(), event("f-00000001")]).await;
    r.follower.stop();
}

#[tokio::test]
async fn the_pause_grows_with_each_end_and_is_the_first_again_after_a_long_run() {
    let r = rig(50, 400, 60_000);
    let (_, _leave) = r.subscribe();
    r.until_started(1).await;
    for (at, pause) in [50, 100, 200, 400, 400].into_iter().enumerate() {
        let ended = Instant::now();
        r.end(at);
        r.until_started(at + 2).await;
        let waited = r.children.lock().unwrap()[at + 1].at - ended;
        assert!(waited >= Duration::from_millis(pause), "{at}: {waited:?}");
    }
    sleep(450).await;
    let ended = Instant::now();
    r.end(5);
    r.until_started(7).await;
    let waited = r.children.lock().unwrap()[6].at - ended;
    assert!(waited < Duration::from_millis(400), "{waited:?}");
    r.follower.stop();
}

#[tokio::test]
async fn a_command_that_cannot_be_started_is_tried_again_and_nothing_of_that_time_is_lost() {
    let r = rig(20, 40, 60_000);
    r.failing.store(true, Ordering::SeqCst);
    let (seen, _leave) = r.subscribe();
    until(|| r.sinces.lock().unwrap().len() >= 2).await;
    assert_eq!(*seen.lock().unwrap(), [began()]);
    r.now.fetch_add(5000, Ordering::SeqCst);
    r.failing.store(false, Ordering::SeqCst);
    r.until_started(1).await;
    let sinces: HashSet<String> = r.sinces.lock().unwrap().iter().cloned().collect();
    assert_eq!(sinces, HashSet::from(["2026-01-31T15:00:00Z".to_string()]));
    until_seen(&seen, &[began(), began()]).await;
    r.follower.stop();
}

#[tokio::test]
async fn a_change_of_the_settings_starts_the_command_again_and_nothing_else_does() {
    let r = rig(60_000, 60_000, 20);
    let (seen, _leave) = r.subscribe();
    r.until_started(1).await;
    sleep(100).await;
    assert_eq!(r.started(), 1);
    r.now.fetch_add(200_000, Ordering::SeqCst);
    *r.settings.lock().unwrap() = "b".into();
    r.until_started(2).await;
    assert!(r.killed(0));
    assert!(!r.killed(1));
    assert_eq!(r.since(1), "2026-01-31T15:03:20Z");
    until_seen(&seen, &[began(), began()]).await;
    sleep(100).await;
    assert_eq!(r.started(), 2);

    // A pause ends with a change too.
    r.end(1);
    sleep(50).await;
    assert_eq!(r.started(), 2);
    *r.settings.lock().unwrap() = "c".into();
    r.until_started(3).await;
    r.follower.stop();
}

#[tokio::test]
async fn nothing_is_started_after_the_follower_was_stopped() {
    let r = rig(20, 40, 20);
    let (_, _leave) = r.subscribe();
    r.until_started(1).await;
    r.follower.stop();
    assert!(r.killed(0));
    let (seen, _leave) = r.subscribe();
    *r.settings.lock().unwrap() = "b".into();
    sleep(150).await;
    assert_eq!(r.started(), 1);
    assert!(seen.lock().unwrap().is_empty());
}

#[tokio::test]
async fn a_command_that_was_not_yet_started_is_not_when_the_follower_is_stopped() {
    let r = rig(20, 40, 20);
    let (_, _leave) = r.subscribe();
    r.follower.stop();
    sleep(100).await;
    assert!(r.sinces.lock().unwrap().is_empty());
}

#[cfg(unix)]
#[tokio::test]
async fn the_program_of_this_machine_is_started_with_the_configuration_and_ended_by_the_stop() {
    let dir = tempfile::tempdir().unwrap();
    let here = dir.path().to_string_lossy().to_string();
    std::fs::write(dir.path().join("event"), line("f-00000001")).unwrap();
    support::executable(
        &dir.path().join("bin/synapse"),
        "#!/bin/sh\necho \"$$ $SYNAPSE_WORK_DIR $MARK $*\" > \"$SYNAPSE_WORK_DIR/started\"\n\
         cat \"$SYNAPSE_WORK_DIR/event\"\nexec sleep 60\n",
    );
    let config = json!({ "workDir": here, "definitionPaths": [], "env": { "MARK": "x" } });
    let config_file = dir.path().join("config.json");
    std::fs::write(&config_file, config.to_string()).unwrap();
    let path = format!("{here}/bin:/usr/bin:/bin");
    let follower = BrainFollower::system(
        support::environment(dir.path(), &[("PATH", &path)]),
        config_file,
    );
    let seen: Seen = Arc::new(Mutex::new(vec![]));
    let kept = seen.clone();
    let _leave = follower.subscribe(Arc::new(move |m| kept.lock().unwrap().push(m)));
    until_seen(&seen, &[began(), event("f-00000001")]).await;

    let started = std::fs::read_to_string(dir.path().join("started")).unwrap();
    let (pid, rest) = started.trim().split_once(' ').unwrap();
    let expected = format!("{here} x brain log --follow --format json --since 20");
    assert!(rest.starts_with(&expected), "{rest}");
    let pid: i32 = pid.parse().unwrap();
    // SAFETY: signal 0 only asks whether the process is there.
    let runs = || unsafe { libc::kill(pid, 0) } == 0;
    assert!(runs());
    follower.stop();
    until(|| !runs()).await;
}
