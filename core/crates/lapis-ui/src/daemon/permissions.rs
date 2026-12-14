use super::client::Query;
use lapis_core::DaemonRequest as Q;

// Keep a concrete instance of each wire variant. Exercise validation alone,
// before a socket could be opened, even for previously read-like RPCs.
#[test]
fn snapshots_reject_every_desktop_request() {
    assert!(Query::try_from(Q::List).is_ok());
    assert!(Query::try_from(Q::Ping).is_ok());
    for request in [
        Q::Spawn {
            title: None,
            category: None,
            harness: None,
            program: None,
            args: None,
            cwd: None,
            cols: None,
            rows: None,
            model: None,
            effort: None,
            conversation_path: None,
            remote_host: None,
            mode: None,
        },
        Q::Send {
            id: String::new(),
            text: String::new(),
        },
        Q::DraftPrompt {
            id: String::new(),
            text: String::new(),
        },
        Q::SendPrompt {
            id: String::new(),
            text: String::new(),
        },
        Q::SendNow {
            id: String::new(),
            text: String::new(),
        },
        Q::Interrupt { id: String::new() },
        Q::FocusAgent { id: String::new() },
        Q::MarkAllSeen,
        Q::Capture { id: String::new() },
        Q::Render {
            id: String::new(),
            since_revision: None,
        },
        Q::Transcript {
            id: String::new(),
            max_items: None,
        },
        Q::SetViewMode {
            id: String::new(),
            mode: String::new(),
        },
        Q::SetModel {
            id: String::new(),
            model: String::new(),
            effort: String::new(),
        },
        Q::MarkOfferSeen {
            id: String::new(),
            key: String::new(),
        },
        Q::UseOffer {
            id: String::new(),
            key: String::new(),
            send: false,
        },
        Q::BrowserOpen { url: String::new() },
        Q::Resize {
            id: String::new(),
            cols: 1,
            rows: 1,
        },
        Q::Scroll {
            id: String::new(),
            delta: 1,
        },
        Q::SyncMirror,
        Q::CreateCategory {
            name: String::new(),
            color: None,
        },
        Q::RenameCategory {
            old_name: String::new(),
            new_name: String::new(),
        },
        Q::SetCategoryColor {
            name: String::new(),
            color: String::new(),
        },
        Q::RemoveCategory {
            name: String::new(),
        },
        Q::ReorderCategory {
            name: String::new(),
            index: 1,
        },
        Q::RenameSession {
            id: String::new(),
            title: String::new(),
        },
        Q::MoveSession {
            id: String::new(),
            category: String::new(),
            index: None,
        },
        Q::RestartSession { id: String::new() },
        Q::ReopenClosed,
        Q::SwitchHarness {
            id: String::new(),
            harness: String::new(),
            model: None,
            effort: None,
            carry_context: false,
        },
        Q::ListConversations {
            query: None,
            limit: None,
        },
        Q::ResumeConversation {
            harness: String::new(),
            conversation_id: String::new(),
            conversation_path: String::new(),
            cwd: String::new(),
            title: String::new(),
            category: None,
        },
        Q::ProbeTools { force: false },
        Q::ListHarnessModels,
        Q::ListSlashCommands {
            harness: String::new(),
            cwd: String::new(),
        },
        Q::GetUsage,
        Q::SearchSessions {
            query: String::new(),
        },
        Q::GetConfig,
        Q::PatchConfig {
            changes: Default::default(),
        },
        Q::UpdateConfig {
            config: Default::default(),
        },
        Q::PlayChime {
            kind: String::new(),
        },
        Q::OpenSideTerminal {
            remote_host: None,
            cwd: None,
        },
        Q::Kill { id: String::new() },
        Q::Shutdown,
    ] {
        assert!(
            matches!(Query::try_from(request),Err(e) if e.kind()==std::io::ErrorKind::PermissionDenied)
        );
    }
}
