mod lifecycle;
mod prompt;
mod query;
mod terminal;
mod workspace;

pub(crate) use lifecycle::restore_saved_sessions;

use crate::state::DaemonState;
use lapis_core::{DaemonRequest, DaemonResponse};
use std::sync::atomic::AtomicBool;
use std::sync::{Arc, Mutex};

pub(crate) fn handle_request(
    req: DaemonRequest,
    state: &Arc<Mutex<DaemonState>>,
    shutdown: &Arc<AtomicBool>,
) -> DaemonResponse {
    match req {
        DaemonRequest::Send { .. }
        | DaemonRequest::Capture { .. }
        | DaemonRequest::Render { .. }
        | DaemonRequest::Scroll { .. }
        | DaemonRequest::SetViewMode { .. }
        | DaemonRequest::Resize { .. }
        | DaemonRequest::OpenSideTerminal { .. } => terminal::handle(req, state),

        DaemonRequest::DraftPrompt { .. }
        | DaemonRequest::SendPrompt { .. }
        | DaemonRequest::SendNow { .. }
        | DaemonRequest::Interrupt { .. }
        | DaemonRequest::SetModel { .. }
        | DaemonRequest::MarkOfferSeen { .. }
        | DaemonRequest::UseOffer { .. } => prompt::handle(req, state),

        DaemonRequest::FocusAgent { .. }
        | DaemonRequest::MarkAllSeen
        | DaemonRequest::BrowserOpen { .. }
        | DaemonRequest::CreateCategory { .. }
        | DaemonRequest::RenameCategory { .. }
        | DaemonRequest::SetCategoryColor { .. }
        | DaemonRequest::RemoveCategory { .. }
        | DaemonRequest::ReorderCategory { .. }
        | DaemonRequest::RenameSession { .. }
        | DaemonRequest::MoveSession { .. } => workspace::handle(req, state),

        DaemonRequest::Spawn { .. }
        | DaemonRequest::RestartSession { .. }
        | DaemonRequest::ReopenClosed
        | DaemonRequest::SwitchHarness { .. }
        | DaemonRequest::ResumeConversation { .. }
        | DaemonRequest::Kill { .. } => lifecycle::handle(req, state),

        DaemonRequest::Ping
        | DaemonRequest::List
        | DaemonRequest::SyncMirror
        | DaemonRequest::Transcript { .. }
        | DaemonRequest::ListConversations { .. }
        | DaemonRequest::ProbeTools { .. }
        | DaemonRequest::ListHarnessModels
        | DaemonRequest::ListSlashCommands { .. }
        | DaemonRequest::GetUsage
        | DaemonRequest::SearchSessions { .. }
        | DaemonRequest::GetConfig
        | DaemonRequest::PatchConfig { .. }
        | DaemonRequest::UpdateConfig { .. }
        | DaemonRequest::PlayChime { .. }
        | DaemonRequest::Shutdown => query::handle(req, state, shutdown),
    }
}
