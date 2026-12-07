#include "result_frames.h"

#include <utility>

#include "capture_seam.h"
#include "engine_state.h"
#include "recorder.h"

namespace tugboat {
namespace engine {

namespace {

void record_held(EngineState* state, Session& session, const OptString& frame,
                 Output* out) {
  std::vector<Event> held = std::move(state->result_frames.held);
  state->result_frames.held.clear();
  for (Event& event : held) {
    event.after_frame = frame;
    record_event(state, session, std::move(event), false, out);
  }
}

// Records what is held without a frame and stops waiting.
void release_held(EngineState* state, Output* out) {
  state->timers.cancel(kResultQuietTimerId, out);
  Session* session = state->live_session();
  if (session == nullptr) {
    state->result_frames.held.clear();
    return;
  }
  record_held(state, *session, std::nullopt, out);
}

}  // namespace

void result_frames_pointer_down(Turn& turn) {
  ResultFrameState& result = turn.state->result_frames;
  if (!result.held.empty() && !result.requested) {
    release_held(turn.state, turn.out);
  }
  // A requested capture still attaches its frame to what it holds.
  result.cause_id.reset();
}

void result_frames_released(Turn& turn, const std::string& tx_id) {
  if (!turn.state->config.interaction.result_frames) return;
  ResultFrameState& result = turn.state->result_frames;
  if (!result.held.empty() && !result.requested) {
    release_held(turn.state, turn.out);
  }
  result.cause_id = tx_id;
  result.cause_released_at_ms = turn.now_ms();
  result.requested = false;
}

bool result_frames_take_network_call(Turn& turn, int64_t start_ms,
                                     Event* event) {
  EngineState& state = *turn.state;
  const InteractionConfig& config = state.config.interaction;
  ResultFrameState& result = state.result_frames;
  if (!config.result_frames || !result.cause_id) return false;
  const int64_t since_release = start_ms - result.cause_released_at_ms;
  if (since_release < 0 || since_release > config.result_cause_window_ms) {
    return false;
  }
  event->related_event_id = result.cause_id;
  const int64_t end_ms = turn.now_ms();
  if (result.requested ||
      end_ms - result.cause_released_at_ms > config.result_max_wait_ms) {
    // Caused, but past the one result frame or the wait.
    record_event(&state, *turn.session, std::move(*event), false, turn.out);
    return true;
  }
  result.held.push_back(std::move(*event));
  state.timers.schedule(kResultQuietTimerId,
                        turn.at.mono_us + config.result_quiet_ms * 1000,
                        turn.out);
  return true;
}

void result_frames_quiet(Turn& turn) {
  EngineState& state = *turn.state;
  ResultFrameState& result = state.result_frames;
  if (result.held.empty() || result.requested) return;
  if (!result.cause_id) {
    release_held(&state, turn.out);
    return;
  }
  result.requested = true;
  CaptureAsk ask;
  ask.trigger = FrameTrigger::kResult;
  ask.related_event_id = result.cause_id;
  state.captures.request(turn, {CaptureOwner::Kind::kResult, *result.cause_id},
                         ask);
}

void finish_result_frame(Turn& turn, const std::string& cause_id,
                         const CaptureResolution& resolution) {
  ResultFrameState& result = turn.state->result_frames;
  if (result.held.empty()) return;
  if (!result.held.front().related_event_id ||
      *result.held.front().related_event_id != cause_id) {
    return;
  }
  record_held(turn.state, *turn.session, resolution.frame_id, turn.out);
}

void flush_result_frames(EngineState* state, Output* out) {
  release_held(state, out);
  reset_result_frames(state);
}

void reset_result_frames(EngineState* state) {
  state->result_frames = ResultFrameState{};
}

}  // namespace engine
}  // namespace tugboat
