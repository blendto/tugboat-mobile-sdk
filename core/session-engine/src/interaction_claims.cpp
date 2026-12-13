#include "interaction_claims.h"

#include <vector>

#include "engine_state.h"
#include "tap_settle.h"
#include "turn.h"

namespace tugboat {
namespace engine {

namespace {

// Dart `_claimingIsAvailable`: not in the background, not after the end.
Session* claiming_session(EngineState* state) {
  if (state->lifecycle != LifecycleState::kActive) return nullptr;
  return state->live_session();
}

}  // namespace

const char* claim_outcome_name(ClaimOutcome outcome) {
  switch (outcome) {
    case ClaimOutcome::kClaimed:
      return "claimed";
    case ClaimOutcome::kNone:
      return "none";
    case ClaimOutcome::kCompeting:
      return "competing";
    case ClaimOutcome::kNavigatorMismatch:
      return "navigator_mismatch";
    case ClaimOutcome::kWindowExpired:
      return "window_expired";
  }
  return "none";
}

InteractionClaim claim_interaction_cause(EngineState* state, const At& at,
                                         const OptString& navigator_id) {
  InteractionClaim claim;
  Session* session = claiming_session(state);
  if (session == nullptr) return claim;
  const InteractionRegistry& registry = state->interactions.registry;
  const int64_t now_ms = session->at_ms(at.mono_us);
  const std::vector<TransactionPtr> eligible =
      registry.claimable(now_ms, session->id());
  if (eligible.size() > 1) {
    claim.outcome = ClaimOutcome::kCompeting;
    return claim;
  }
  if (eligible.empty()) {
    if (registry.missed_claim_window(
            now_ms, session->id(),
            state->config.interaction.claim_window_ms)) {
      claim.outcome = ClaimOutcome::kWindowExpired;
    }
    return claim;
  }
  Transaction& tx = *eligible.front();
  // The navigator that changed must be the tap's claim navigator or one of
  // its ancestors: a tap inside a tab's stack causes a push on the root
  // stack, never a change in a child or a sibling of where it landed.
  const OptString& claim_navigator = tx.origin.claim_navigator_id;
  if (navigator_id && claim_navigator &&
      !state->navigation.registry.is_self_or_ancestor(*navigator_id,
                                                      *claim_navigator)) {
    claim.outcome = ClaimOutcome::kNavigatorMismatch;
    return claim;
  }
  tx.claimed = true;
  const bool window_active = state->config.interaction.claim_window_ms > 0;
  claim.outcome = ClaimOutcome::kClaimed;
  claim.interaction_id = tx.id();
  claim.attribution = tx.stage == TransactionStage::kPending || !window_active
                          ? ClaimAttribution::kDirect
                          : ClaimAttribution::kDelayedLikely;
  return claim;
}

void wake_claimed_tap(EngineState* state, const std::string& interaction_id,
                      const At& at, Output* out) {
  Session* session = state->live_session();
  if (session == nullptr) return;
  Turn turn{state, session, at, out};
  wake_tap_settle(turn, interaction_id);
}

void attach_route_frame(EngineState* state, const std::string& interaction_id,
                        const OptString& frame_id) {
  if (!frame_id) return;
  const TransactionPtr tx = state->interactions.registry.find(interaction_id);
  if (tx != nullptr) tx->after_frame = frame_id;
}

}  // namespace engine
}  // namespace tugboat
