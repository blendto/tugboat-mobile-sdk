// Result frames (BLE-782): a frame of what a tap's network calls rendered.
//
// An interaction's `afterFrame` is taken right after release, before any
// asynchronous result has rendered. A network call that starts within
// `interaction.resultCauseWindowMs` after the latest pointer release (and
// before the next pointer-down) is caused by that interaction. When a caused
// call finishes, the engine holds its `network_call` event and arms
// `result.quiet` for `interaction.resultQuietMs`; each further caused call
// re-arms it. When it fires, the engine asks for one `result` capture. Every
// held call is then recorded with `relatedEventId` (the interaction) and
// `afterFrame` (the result frame, when the capture produced one). At most one
// result frame per interaction: a caused call after it carries only
// `relatedEventId`. A pointer-down, a teardown, or `resultFrames: false`
// records what is held at once, without a frame. Calls that finish more than
// `interaction.resultMaxWaitMs` after the release are not held.
//
// Not part of the C ABI.
#ifndef TUGBOAT_SESSION_ENGINE_RESULT_FRAMES_H
#define TUGBOAT_SESSION_ENGINE_RESULT_FRAMES_H

#include <cstdint>
#include <optional>
#include <string>
#include <vector>

#include "capture_types.h"
#include "models.h"
#include "output.h"
#include "turn.h"

namespace tugboat {
namespace engine {

struct EngineState;
class Session;

// `result.quiet`: the caused calls have been quiet for `resultQuietMs`.
constexpr char kResultQuietTimerId[] = "result.quiet";

struct ResultFrameState {
  // The interaction whose release opened the cause window, and when.
  OptString cause_id;
  int64_t cause_released_at_ms = 0;
  // The result capture was asked for: later caused calls are not held.
  bool requested = false;
  // `network_call` events waiting for the result frame, in finish order.
  std::vector<Event> held;
};

// A pointer went down: what is held is recorded without a frame, and the
// cause window closes.
void result_frames_pointer_down(Turn& turn);
// `tx_id` was released at `turn.now_ms()`: it opens a new cause window.
void result_frames_released(Turn& turn, const std::string& tx_id);

// A `network_call` event for a call that started at `start_ms` (session
// `atMs`) and finished at `turn.now_ms()`. Returns true when the engine took
// the event (held for a result frame, or recorded with its cause); false when
// the caller records it as before.
bool result_frames_take_network_call(Turn& turn, int64_t start_ms,
                                     Event* event);

// `result.quiet` fired.
void result_frames_quiet(Turn& turn);
// The result capture resolved.
void finish_result_frame(Turn& turn, const std::string& cause_id,
                         const CaptureResolution& resolution);

// Teardown and session start: records what is held without a frame, cancels
// the quiet timer, and forgets the cause.
void flush_result_frames(EngineState* state, Output* out);
void reset_result_frames(EngineState* state);

}  // namespace engine
}  // namespace tugboat

#endif  // TUGBOAT_SESSION_ENGINE_RESULT_FRAMES_H
