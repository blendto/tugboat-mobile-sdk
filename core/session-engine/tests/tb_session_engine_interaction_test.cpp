// Unit tests for the interaction module's parts (docs/stateful-engine.md
// section 9): the pure gesture classifier, the pointer tracker's signals,
// the registry's claim and sweep rules, the payload rules, and the claim
// API navigation calls. End-to-end
// behaviour is pinned by conformance/engine/scenario/ instead.
#include <fstream>
#include <memory>
#include <sstream>
#include <optional>
#include <string>
#include <utility>
#include <variant>
#include <vector>

#include "engine.h"
#include "frame_store.h"
#include "gesture_classifier.h"
#include "interaction_claims.h"
#include "interaction_payload.h"
#include "interaction_registry.h"
#include "json.h"
#include "pointer_tracker.h"
#include "conformance_files.h"
#include "unit_support.h"

namespace {

using namespace tugboat::engine;  // NOLINT: test file

std::string to_json(const Value& value) {
  std::string out;
  write_json(value, &out, nullptr);
  return out;
}

// ------------------------------------------------------------ classifier

void test_classify_cluster_table() {
  const GestureConfig config;  // Flutter: 18 / 36 / 18 / 1.08
  struct Case {
    ClusterSample sample;
    std::optional<Gesture> expected;
  };
  const Case cases[] = {
      // Span grows by exactly scaleSlop: zoom in, even with travel.
      {{2, 100, 118, {0, 0}, {0, 50}}, Gesture::kZoomIn},
      {{2, 100, 82, {0, 0}, {0, 0}}, Gesture::kZoomOut},
      // Span change below the slop and travel below panSlop: nothing.
      {{2, 100, 117.9, {0, 0}, {0, 35.9}}, std::nullopt},
      {{2, 100, 100, {0, 0}, {0, 36}}, Gesture::kPan},
      {{3, 100, 100, {0, 0}, {36, 0}}, Gesture::kSwipe},
      // Without a start span only travel can classify.
      {{2, 0, 50, {0, 0}, {0, 0}}, std::nullopt},
  };
  for (const Case& c : cases) {
    CHECK(classify_cluster(config, c.sample) == c.expected);
  }
}

void test_classify_trackpad_and_slop() {
  GestureConfig config;
  CHECK(classify_trackpad(config, 1.08, {0, 0}) == Gesture::kZoomIn);
  CHECK(classify_trackpad(config, 1 / 1.08, {0, 0}) == Gesture::kZoomOut);
  CHECK(classify_trackpad(config, 0.95, {0, 35}) == std::nullopt);
  CHECK(classify_trackpad(config, 1.0, {0, 36}) == Gesture::kPan);
  CHECK(classify_trackpad(config, 0, {0, 0}) == std::nullopt);
  CHECK(!exceeds_touch_slop(config, {0, 0}, {17.9, 0}));
  CHECK(exceeds_touch_slop(config, {0, 0}, {0, 18}));
  // Thresholds are toolkit parameters.
  config.touch_slop = 8;
  CHECK(exceeds_touch_slop(config, {0, 0}, {8, 0}));
  CHECK(max_span({{0, 0}, {3, 4}, {1, 1}}) == 5);
  CHECK(centroid_of({{0, 0}, {2, 4}}) == (Point{1, 2}));
}

// --------------------------------------------------------- pointer tracker

std::string kinds(const PointerSignals& signals) {
  std::string out;
  for (const PointerSignal& signal : signals) {
    static const char* const kNames[] = {"down", "swipe", "cluster",
                                         "suppress", "up", "cancel"};
    out += (out.empty() ? "" : " ");
    out += kNames[signal.index()];
    if (const auto* cluster = std::get_if<MarkClusterSignal>(&signal)) {
      out += std::string(":") + gesture_name(cluster->gesture);
    }
  }
  return out;
}

void test_tracker_single_pointer() {
  const GestureConfig config;
  PointerTracker tracker;
  PointerSignals out;
  tracker.down(1, {0, 0}, std::nullopt, false, &out);
  tracker.move(config, 1, {0, 20}, &out);
  tracker.move(config, 1, {0, 40}, &out);  // marked once
  tracker.up(config, 1, {0, 40}, std::nullopt, false, &out);
  CHECK_EQ(kinds(out), "down swipe up");
  out.clear();
  tracker.move(config, 1, {0, 80}, &out);  // forgotten after up
  tracker.up(config, 9, {0, 0}, std::nullopt, false, &out);
  CHECK(out.empty());
}

void test_tracker_cluster_pan_and_late_finger() {
  const GestureConfig config;
  PointerTracker tracker;
  PointerSignals out;
  tracker.down(1, {100, 400}, std::nullopt, false, &out);
  tracker.down(2, {200, 400}, std::nullopt, false, &out);
  tracker.move(config, 1, {100, 450}, &out);
  tracker.move(config, 2, {200, 450}, &out);
  CHECK_EQ(kinds(out), "down down cluster:pan suppress");
  out.clear();
  // A finger joining a classified cluster is absorbed at once.
  tracker.down(3, {300, 450}, std::nullopt, false, &out);
  CHECK_EQ(kinds(out), "down suppress");
  out.clear();
  tracker.up(config, 1, {100, 450}, std::nullopt, false, &out);
  tracker.up(config, 2, {200, 450}, std::nullopt, false, &out);
  CHECK(out.empty());  // the gesture waits for every contact
  tracker.up(config, 3, {300, 460}, std::nullopt, false, &out);
  CHECK_EQ(kinds(out), "cluster:pan up");
  const auto& up = std::get<PointerUpSignal>(out.back());
  CHECK(up.pointer == 1);
  // The primary's last point plus active-centroid travel since it lifted.
  CHECK(up.position == (Point{100, 460}));
}

void test_tracker_cancel_and_pan_zoom() {
  const GestureConfig config;
  PointerTracker tracker;
  PointerSignals out;
  tracker.down(1, {0, 0}, std::nullopt, false, &out);
  tracker.down(2, {50, 0}, std::nullopt, false, &out);
  tracker.cancel(2, {50, 0}, &out);
  CHECK_EQ(kinds(out), "down down cancel suppress");
  CHECK(std::get<PointerCancelSignal>(out[2]).pointer == 1);
  out.clear();
  tracker.pan_zoom_start(7, {10, 10}, false, &out);
  tracker.pan_zoom_update(config, 8, {10, 10}, {0, 90}, 1, &out);  // other id
  tracker.pan_zoom_update(config, 7, {10, 10}, {0, 40}, 1, &out);
  tracker.pan_zoom_end(7, {10, 10}, false, &out);
  CHECK_EQ(kinds(out), "down cluster:pan up");
  CHECK(std::get<PointerUpSignal>(out.back()).position == (Point{10, 50}));
  out.clear();
  tracker.pan_zoom_start(7, {10, 10}, false, &out);
  tracker.reset();
  tracker.pan_zoom_end(7, {10, 10}, false, &out);
  CHECK_EQ(kinds(out), "down");
}

// BLE-688: the cluster's mark is sticky, wherever it was set.
bool final_up_sensitive(const PointerSignals& out) {
  return std::get<PointerUpSignal>(out.back()).sensitive;
}

bool last_cluster_sensitive(const PointerSignals& out) {
  bool sensitive = false;
  for (const PointerSignal& signal : out) {
    if (const auto* cluster = std::get_if<MarkClusterSignal>(&signal)) {
      sensitive = cluster->sensitive;
    }
  }
  return sensitive;
}

// Two fingers pinch (classified), then [lift] runs, then the rest lift.
void test_tracker_cluster_mark_is_sticky() {
  const GestureConfig config;
  // Unmarked baseline.
  {
    PointerTracker tracker;
    PointerSignals out;
    tracker.down(1, {100, 400}, std::nullopt, false, &out);
    tracker.down(2, {200, 400}, std::nullopt, false, &out);
    tracker.move(config, 2, {300, 400}, &out);
    tracker.up(config, 2, {300, 400}, std::nullopt, false, &out);
    tracker.up(config, 1, {100, 400}, std::nullopt, false, &out);
    CHECK(!final_up_sensitive(out));
    CHECK(!last_cluster_sensitive(out));
  }
  // A: only the second finger's up is marked, after classification.
  {
    PointerTracker tracker;
    PointerSignals out;
    tracker.down(1, {100, 400}, std::nullopt, false, &out);
    tracker.down(2, {200, 400}, std::nullopt, false, &out);
    tracker.move(config, 2, {300, 400}, &out);
    out.clear();
    tracker.up(config, 2, {300, 400}, std::nullopt, true, &out);
    // The mark reaches the gesture at once, before any lift, so a pause or
    // cancel from here on still publishes it redacted.
    CHECK(last_cluster_sensitive(out));
    tracker.up(config, 1, {100, 400}, std::nullopt, false, &out);
    CHECK(final_up_sensitive(out));
    CHECK(last_cluster_sensitive(out));
  }
  // B: only the primary's up is marked.
  {
    PointerTracker tracker;
    PointerSignals out;
    tracker.down(1, {100, 400}, std::nullopt, false, &out);
    tracker.down(2, {200, 400}, std::nullopt, false, &out);
    tracker.move(config, 2, {300, 400}, &out);
    tracker.up(config, 1, {100, 400}, std::nullopt, true, &out);
    tracker.up(config, 2, {300, 400}, std::nullopt, false, &out);
    CHECK(final_up_sensitive(out));
    CHECK(last_cluster_sensitive(out));
  }
  // C: a marked third finger joins the classified cluster and lifts at once.
  {
    PointerTracker tracker;
    PointerSignals out;
    tracker.down(1, {100, 400}, std::nullopt, false, &out);
    tracker.down(2, {200, 400}, std::nullopt, false, &out);
    tracker.move(config, 2, {300, 400}, &out);
    out.clear();
    tracker.down(3, {150, 400}, std::nullopt, true, &out);
    CHECK(last_cluster_sensitive(out));  // at once, not at the lift
    tracker.up(config, 3, {150, 400}, std::nullopt, false, &out);
    tracker.up(config, 2, {300, 400}, std::nullopt, false, &out);
    tracker.up(config, 1, {100, 400}, std::nullopt, false, &out);
    CHECK(final_up_sensitive(out));
    CHECK(last_cluster_sensitive(out));
  }
  // D: a repeated marked down for a member the classified cluster holds (no up
  // between), for the second finger and for the primary. The mark is sent
  // before the down signal, so a primary's down that abandons the gesture
  // finds it marked.
  for (int64_t repeated : {2, 1}) {
    PointerTracker tracker;
    PointerSignals out;
    tracker.down(1, {100, 400}, std::nullopt, false, &out);
    tracker.down(2, {200, 400}, std::nullopt, false, &out);
    tracker.move(config, 2, {300, 400}, &out);
    out.clear();
    tracker.down(repeated, {150, 400}, std::nullopt, true, &out);
    CHECK(!out.empty() && std::holds_alternative<MarkClusterSignal>(out[0]));
    CHECK(last_cluster_sensitive(out));
  }
  // A mark on a down before the cluster forms carries over too.
  {
    PointerTracker tracker;
    PointerSignals out;
    tracker.down(1, {100, 400}, std::nullopt, false, &out);
    tracker.down(2, {200, 400}, std::nullopt, true, &out);
    tracker.move(config, 1, {100, 450}, &out);
    tracker.move(config, 2, {200, 450}, &out);
    tracker.up(config, 2, {200, 450}, std::nullopt, false, &out);
    tracker.up(config, 1, {100, 450}, std::nullopt, false, &out);
    CHECK(final_up_sensitive(out));
  }
  // Trackpad pan/zoom: a mark on start or on end covers the whole gesture.
  for (int variant = 0; variant < 2; ++variant) {
    PointerTracker tracker;
    PointerSignals out;
    tracker.pan_zoom_start(7, {10, 10}, variant == 0, &out);
    tracker.pan_zoom_update(config, 7, {10, 10}, {0, 40}, 1, &out);
    tracker.pan_zoom_end(7, {10, 10}, variant == 1, &out);
    CHECK(final_up_sensitive(out));
    CHECK(variant == 1 || last_cluster_sensitive(out));
  }
}

// ---------------------------------------------------------------- registry

TransactionPtr make_tx(const std::string& id, int64_t pointer,
                       const std::string& session = "s") {
  InteractionOrigin origin;
  origin.interaction_id = id;
  origin.session_id = session;
  return std::make_shared<Transaction>(std::move(origin), pointer);
}

void test_registry_claimable_and_sweep() {
  InteractionRegistry registry;
  const TransactionPtr pending = make_tx("event-1", 1);
  const TransactionPtr swipe = make_tx("event-2", 2);
  const TransactionPtr other_session = make_tx("event-3", 3, "old");
  registry.add_pending(pending);
  registry.add_pending(swipe);
  registry.add_pending(other_session);
  swipe->mark_swipe();
  CHECK(registry.claimable(0, "s").size() == 1);  // swipes and other sessions
  CHECK(registry.first_pending() == pending);
  registry.release(pending);
  pending->claim_deadline_ms = 1250;
  CHECK(pending->stage == TransactionStage::kReleased);
  CHECK(registry.claimable(1250, "s").size() == 1);  // inclusive, fact time
  CHECK(registry.claimable(1251, "s").empty());
  pending->claimed = true;
  CHECK(registry.claimable(0, "s").empty());
  // The sweep honours the fact grace, then the cap, oldest first.
  CHECK(registry.sweep(1299, 50, 8).empty());
  CHECK(registry.sweep(1300, 50, 8).size() == 1);
  CHECK(pending->stage == TransactionStage::kSettling);
  for (int64_t i = 10; i < 13; ++i) {
    const TransactionPtr tx = make_tx("event-" + std::to_string(i), i);
    registry.add_pending(tx);
    registry.release(tx);
    tx->claim_deadline_ms = 5000 + i;
  }
  CHECK(registry.earliest_claim_deadline() == 5010);
  const std::vector<TransactionPtr> evicted = registry.sweep(0, 0, 2);
  CHECK(evicted.size() == 1 && evicted[0]->id() == "event-10");
  CHECK(registry.released_count() == 2);
}

// ------------------------------------------------------------------ payload

void test_coordinate_and_payload() {
  FrameProvenance frame;
  frame.frame_id = "frame-1";
  frame.pixel_width = 100;
  frame.pixel_height = 200;
  frame.context.boundary = BoundaryRect{0, 100, 400, 800};
  RequestContext context;
  context.boundary = BoundaryRect{0, 0, 10, 10};
  // BLE-743: no surface-compatible frame still places the pointer in the
  // engine's boundary rect; without a rect, or outside it, there is no position.
  const CaptureCoordinate boundary_only =
      sample_coordinate({5, 2.5}, nullptr, context);
  CHECK(boundary_only.available);
  CHECK(boundary_only.normalized_x == 0.5 && boundary_only.normalized_y == 0.25);
  CHECK(!sample_coordinate({10.5, 5}, nullptr, context).available);
  RequestContext no_boundary;
  CHECK(!sample_coordinate({5, 5}, nullptr, no_boundary).available);
  CHECK(!sample_coordinate({10, 50}, &frame, context).available);  // outside
  // The frame's own boundary wins over the observed one.
  CHECK(sample_coordinate({400, 900}, &frame, context).available);
  FrameProvenance no_pixels = frame;
  no_pixels.pixel_width = 0;
  CHECK(!sample_coordinate({10, 150}, &no_pixels, context).available);
  // No observed boundary, or another boundary generation: no position.
  CHECK(!sample_coordinate({10, 150}, &frame, RequestContext{}).available);
  RequestContext moved = context;
  moved.boundary_generation = 1;
  CHECK(!sample_coordinate({10, 150}, &frame, moved).available);
  FrameProvenance unbounded = frame;
  unbounded.context.boundary.reset();
  CHECK(sample_coordinate({5, 5}, &unbounded, context).available);

  InteractionOrigin origin;
  origin.interaction_id = "event-4";
  origin.coordinate = sample_coordinate({200, 500}, &frame, context);
  Transaction zoom(origin, 1);
  zoom.mark_cluster(Gesture::kZoomIn, 1.5, 2, false);
  zoom.end_position = Point{200, 1000};
  CHECK_EQ(to_json(interaction_data(zoom)),
           "{\"interactionSchema\":2,\"gesture\":\"zoom_in\",\"payload\":{"
           "\"position\":{\"xNorm\":0.5,\"yNorm\":0.5},\"endPosition\":{"
           "\"xNorm\":0.5,\"yNorm\":1.0},"
           "\"delta\":{\"xNorm\":0.0,\"yNorm\":0.5},"
           "\"pointerCount\":2,\"scale\":1.5}}");
  Transaction cancelled(origin, 2);
  cancelled.gesture = Gesture::kCancelled;
  CHECK_EQ(to_json(interaction_data(cancelled)),
           "{\"interactionSchema\":2,\"gesture\":\"cancelled\"}");
  Transaction scroll(origin, 3);
  scroll.gesture = Gesture::kScroll;
  scroll.target_anchor = Anchor{};
  scroll.target_anchor->fingerprint = "tap-fp";
  scroll.scroll = ScrollFacts{0, 120, 0, std::nullopt};
  const Event event = interaction_event(scroll);
  // Without a scrollable anchor the tap target's fingerprint stands in.
  CHECK_EQ(to_json(event.data),
           "{\"interactionSchema\":2,\"gesture\":\"scroll\","
           "\"targetFingerprint\":\"tap-fp\",\"payload\":{\"position\":{"
           "\"xNorm\":0.5,\"yNorm\":0.5},"
           "\"startOffset\":0.0,\"endOffset\":120.0}}");
  CHECK(event.anchor.has_value());
}

// conformance/interaction_payload_vectors.json, shared with Dart's
// buildInteractionV2Payload: a tap's `routeKey` and, behind the flag,
// `payload.pressDurationMs`.
void test_interaction_payload_vectors() {
  std::ifstream in(std::string(TB_CONFORMANCE_DIR) + "/" +
                   conformance::kInteractionPayloadVectorsFile);
  std::stringstream buffer;
  buffer << in.rdbuf();
  Value doc;
  ParseError parse_error;
  CHECK(parse_json(buffer.str(), 64, &doc, &parse_error));
  const Value* vectors = doc.find("vectors");
  CHECK(vectors && vectors->is_array());
  size_t count = 0;
  for (const Value& vector : vectors->items()) {
    InteractionOrigin origin;
    origin.interaction_id = "event-1";
    origin.at_ms = vector.find("originAtMs")->as_int();
    Transaction tx(origin, 1);
    const std::string gesture = vector.find("gesture")->as_string();
    if (gesture == "swipe") tx.mark_swipe();
    else CHECK_EQ(gesture, std::string("tap"));
    const Value* released = vector.find("releasedAtMs");
    if (released && !released->is_null()) tx.released_at_ms = released->as_int();
    const Value* fingerprint = vector.find("fingerprint");
    if (fingerprint && fingerprint->is_string()) {
      tx.target_anchor = Anchor{};
      tx.target_anchor->fingerprint = fingerprint->as_string();
      tx.target_anchor->fingerprint_parts.push_back(
          Member{"routeKey", *vector.find("routeKey")});
    }
    const Value data = interaction_data(
        tx, vector.find("includePressDuration")->as_bool());
    Value actual = Value::object();
    if (const Value* route_key = data.find("routeKey")) {
      actual.set("routeKey", *route_key);
    }
    const Value* payload = data.find("payload");
    if (payload) {
      if (const Value* duration = payload->find("pressDurationMs")) {
        actual.set("pressDurationMs", *duration);
      }
    }
    CHECK_EQ(to_json(actual), to_json(*vector.find("expected")));
    ++count;
  }
  CHECK(count >= 8);
}

// --------------------------------------------------------------- claim API

const char kConfigure[] =
    "{\"type\":\"engine.configure\",\"input\":{\"host\":{\"app\":{\"name\":"
    "\"a\",\"version\":\"1\",\"buildNumber\":\"7\",\"installationId\":\"i\","
    "\"appId\":\"x\"},\"device\":{\"id\":\"d\",\"platform\":\"android\","
    "\"screenSize\":{\"width\":1,\"height\":1},\"screenDensity\":1,"
    "\"screenDpi\":1,\"screenPixelDensity\":1},\"ip\":{\"ip\":\"0\"},"
    "\"locale\":{}}}}";

bool send(Engine* engine, const std::string& text, std::string* json) {
  Value message;
  ParseError parse_error;
  Value response;
  Error error;
  if (!parse_json(text, 64, &message, &parse_error) ||
      !engine->handle(message, &response, &error)) {
    return false;
  }
  if (json != nullptr) write_json(response, json, nullptr);
  return true;
}

bool send(Engine* engine, const std::string& text) {
  return send(engine, text, nullptr);
}

std::string pointer(const char* phase, int pointer_id, int64_t mono_us) {
  return "{\"type\":\"input.pointer\",\"at\":{\"monoUs\":" +
         std::to_string(mono_us) + "},\"input\":{\"pointerId\":" +
         std::to_string(pointer_id) + ",\"phase\":\"" + phase +
         "\",\"x\":1,\"y\":1,\"device\":\"touch\"}}";
}

void test_claim_api() {
  Engine engine;
  CHECK(send(&engine, kConfigure));
  CHECK(send(&engine,
             "{\"type\":\"session.start\",\"at\":{\"monoUs\":0,\"wallUs\":0},"
             "\"input\":{\"viewport\":{\"width\":1,\"height\":1},\"platform\":"
             "\"android\",\"sessionEpoch\":0,\"idSeed\":\"1111111111111111111111111111111111111111111111111111111111111111\"}}"));
  EngineState& state = engine.state();
  At at{50000, std::nullopt};
  CHECK(claim_interaction_cause(&state, at, std::nullopt).outcome ==
        ClaimOutcome::kNone);
  // A pointer still down is claimed directly.
  CHECK(send(&engine, pointer("down", 1, 10000)));
  InteractionClaim claim = claim_interaction_cause(&state, at, OptString("n"));
  CHECK(claim.outcome == ClaimOutcome::kClaimed);
  CHECK(claim.attribution == ClaimAttribution::kDirect);
  // Stream index 0 is the session id, 1 the session_start event, 2 the
  // pointer-down (ids from seed 0x11 * 32).
  CHECK_EQ(claim.interaction_id, "event-ebeddfd2-b7f9-409e-89ce-bbf04e2f85c6");
  // Single use.
  CHECK(claim_interaction_cause(&state, at, std::nullopt).outcome ==
        ClaimOutcome::kNone);
  // Two released taps compete; one in its window is delayed_likely.
  CHECK(send(&engine, pointer("up", 1, 20000)));
  CHECK(send(&engine, pointer("down", 2, 30000)));
  CHECK(send(&engine, pointer("up", 2, 40000)));
  CHECK(send(&engine, pointer("down", 3, 41000)));
  CHECK(send(&engine, pointer("up", 3, 42000)));
  CHECK(claim_interaction_cause(&state, at, std::nullopt).outcome ==
        ClaimOutcome::kCompeting);
  CHECK(send(&engine, pointer("cancel", 2, 43000)));
  claim = claim_interaction_cause(&state, at, std::nullopt);
  CHECK(claim.outcome == ClaimOutcome::kClaimed);
  CHECK(claim.attribution == ClaimAttribution::kDelayedLikely);
  CHECK_EQ(claim.interaction_id, "event-d334c9d8-6307-404f-8841-d777c7614a76");
  // Past the window (fact time) nothing is eligible: within one more window
  // of the deadline (51 ms + 1250 ms) the tap missed it, later there is none.
  CHECK(send(&engine, pointer("down", 4, 50000)));
  CHECK(send(&engine, pointer("up", 4, 51000)));
  CHECK(claim_interaction_cause(&state, At{2000000, std::nullopt},
                                std::nullopt)
            .outcome == ClaimOutcome::kWindowExpired);
  CHECK(claim_interaction_cause(&state, At{2551000, std::nullopt},
                                std::nullopt)
            .outcome == ClaimOutcome::kWindowExpired);
  CHECK(claim_interaction_cause(&state, At{2552000, std::nullopt},
                                std::nullopt)
            .outcome == ClaimOutcome::kNone);
  // The changed navigator must be the claim navigator or an ancestor of it:
  // a child or a sibling is a mismatch, which leaves the tap unclaimed.
  NavigatorRegistry& navigators = state.navigation.registry;
  CHECK_EQ(navigators.navigator("root", std::nullopt), "nav-0");
  CHECK_EQ(navigators.navigator("tab-a", OptString("root")), "nav-1");
  CHECK_EQ(navigators.navigator("tab-b", OptString("root")), "nav-2");
  CHECK_EQ(navigators.navigator("inner", OptString("tab-a")), "nav-3");
  const auto pend = [&](const std::string& id) {
    InteractionOrigin origin;
    origin.interaction_id = id;
    origin.session_id = state.session->id();
    origin.claim_navigator_id = "nav-1";
    state.interactions.registry.clear();
    state.interactions.registry.add_pending(
        std::make_shared<Transaction>(std::move(origin), 9));
  };
  pend("event-sibling");
  CHECK(claim_interaction_cause(&state, at, OptString("nav-2")).outcome ==
        ClaimOutcome::kNavigatorMismatch);
  CHECK(claim_interaction_cause(&state, at, OptString("nav-3")).outcome ==
        ClaimOutcome::kNavigatorMismatch);
  CHECK(claim_interaction_cause(&state, at, OptString("nav-1")).outcome ==
        ClaimOutcome::kClaimed);
  pend("event-ancestor");
  CHECK(claim_interaction_cause(&state, at, OptString("nav-0")).outcome ==
        ClaimOutcome::kClaimed);
}

// The deepest visible navigator: down from the root through host routes,
// the most recently active child where several share a host.
void test_claim_navigator() {
  NavigatorRegistry r;
  const std::string root = r.navigator("root", std::nullopt);
  const std::string home = r.navigator("home", OptString("root"),
                                       OptString("a-tabs"));
  const std::string profile = r.navigator("profile", OptString("root"),
                                          OptString("a-tabs"));
  CHECK(!r.claim_navigator(std::nullopt));
  // No stacks: the visible navigator itself.
  CHECK_EQ(*r.claim_navigator(OptString(root)), root);
  r.push(root, r.route_instance("a-tabs"));
  r.push(home, r.route_instance("a-home-list"));
  r.push(profile, r.route_instance("a-profile-main"));
  // Both tabs are hosted by the root's top; profile changed last.
  CHECK_EQ(*r.claim_navigator(OptString(root)), profile);
  CHECK_EQ(*r.claim_navigator(OptString(home)), profile);
  // Shown again (a dropped seed touches it): home wins.
  r.touch(home);
  CHECK_EQ(*r.claim_navigator(OptString(root)), home);
  CHECK_EQ(*r.claim_navigator(OptString(profile)), home);
  // A route covering the host: the root is the deepest.
  r.push(root, r.route_instance("a-paywall"));
  CHECK_EQ(*r.claim_navigator(OptString(home)), root);
  // Popped: the host is the top again.
  r.pop(root, std::nullopt);
  CHECK_EQ(*r.claim_navigator(OptString(root)), home);
  // A child with no known host is reached only from the visible route.
  const std::string legacy = r.navigator("legacy", OptString("root"));
  r.push(legacy, r.route_instance("a-legacy"));
  CHECK_EQ(*r.claim_navigator(OptString(root)), home);
  CHECK_EQ(*r.claim_navigator(OptString(legacy)), home);
  // An unseen host route (not yet numbered) hosts nothing, and naming it
  // numbers no route.
  const std::string late = r.navigator("late", OptString("legacy"),
                                       OptString("a-unseen"));
  r.push(late, r.route_instance("a-late"));
  CHECK(!r.peek_route_instance(OptString("a-unseen")));
  CHECK(r.is_self_or_ancestor(root, late));
  CHECK(!r.is_self_or_ancestor(late, root));
  CHECK(!r.is_self_or_ancestor(home, profile));
}

void test_wake_claimed_tap() {
  Engine engine;
  CHECK(send(&engine, kConfigure));
  CHECK(send(&engine,
             "{\"type\":\"session.start\",\"at\":{\"monoUs\":0,\"wallUs\":0},"
             "\"input\":{\"viewport\":{\"width\":1,\"height\":1},\"platform\":"
             "\"android\",\"sessionEpoch\":0,\"idSeed\":\"1111111111111111111111111111111111111111111111111111111111111111\"}}"));
  // The initial capture resolves, so the tap's capture is not queued.
  CHECK(send(&engine,
             "{\"type\":\"capture.result\",\"at\":{\"monoUs\":5000},"
             "\"input\":{\"requestId\":\"capture-0\","
             "\"outcome\":\"failed\"}}"));
  CHECK(send(&engine, pointer("down", 1, 10000)));
  CHECK(send(&engine, pointer("up", 1, 20000)));
  std::string json;
  CHECK(send(&engine,
             "{\"type\":\"timer.fired\",\"at\":{\"monoUs\":1020000},\"input\":"
             "{\"timerId\":\"interaction.settle.event-ebeddfd2-b7f9-409e-89ce-bbf04e2f85c6\"}}",
             &json));
  CHECK(unit::contains(json, "\"atMonoUs\":1270000"));  // claim-window wait
  EngineState& state = engine.state();
  const At at{1100000, std::nullopt};
  CHECK(claim_interaction_cause(&state, at, std::nullopt).outcome ==
        ClaimOutcome::kClaimed);
  Output out;
  wake_claimed_tap(&state, "event-ebeddfd2-b7f9-409e-89ce-bbf04e2f85c6", at, &out);
  const std::string effects = to_json(effects_json(out.effects));
  CHECK(unit::contains(effects, "\"timer.cancel\""));
  CHECK(unit::contains(effects, "\"capture.request\""));
  Output again;
  wake_claimed_tap(&state, "event-ebeddfd2-b7f9-409e-89ce-bbf04e2f85c6", at, &again);  // already capturing
  CHECK(again.effects.empty());
}

}  // namespace

int main() {
  test_classify_cluster_table();
  test_classify_trackpad_and_slop();
  test_tracker_single_pointer();
  test_tracker_cluster_pan_and_late_finger();
  test_tracker_cancel_and_pan_zoom();
  test_tracker_cluster_mark_is_sticky();
  test_registry_claimable_and_sweep();
  test_coordinate_and_payload();
  test_interaction_payload_vectors();
  test_claim_api();
  test_claim_navigator();
  test_wake_claimed_tap();
  return unit::finish("interaction");
}
