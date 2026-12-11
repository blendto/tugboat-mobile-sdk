#include "interaction_payload.h"

#include <algorithm>
#include <optional>
#include <string>
#include <utility>

namespace tugboat {
namespace engine {

namespace {

struct Normalized {
  double x = 0;
  double y = 0;
};

Value normalized_json(const Normalized& point) {
  Value out = Value::object();
  out.set("xNorm", Value::number(point.x));
  out.set("yNorm", Value::number(point.y));
  return out;
}

double clamp_unit(double value) { return std::min(1.0, std::max(0.0, value)); }

// Dart `interactionNormalizedPosition`.
std::optional<Normalized> start_position(const CaptureCoordinate& coordinate) {
  if (!coordinate.available || coordinate.normalized_x < 0 ||
      coordinate.normalized_x > 1 || coordinate.normalized_y < 0 ||
      coordinate.normalized_y > 1) {
    return std::nullopt;
  }
  return Normalized{coordinate.normalized_x, coordinate.normalized_y};
}

// Dart `interactionNormalizedPoint`: clamped onto the origin's boundary.
std::optional<Normalized> end_point(Point point,
                                    const CaptureCoordinate& reference) {
  if (!reference.available || reference.boundary_width <= 0 ||
      reference.boundary_height <= 0) {
    return std::nullopt;
  }
  return Normalized{
      clamp_unit((point.x - reference.boundary_x) / reference.boundary_width),
      clamp_unit((point.y - reference.boundary_y) / reference.boundary_height)};
}

bool non_empty(const OptString& value) { return value && !value->empty(); }

const std::optional<Anchor>& publication_anchor(const Transaction& tx) {
  if (tx.gesture == Gesture::kScroll && tx.scroll && tx.scroll->anchor) {
    return tx.scroll->anchor;
  }
  return tx.target_anchor;
}

// Dart `_interactionFingerprint`.
OptString target_fingerprint(const Transaction& tx) {
  if (tx.gesture == Gesture::kScroll && tx.scroll && tx.scroll->anchor &&
      tx.scroll->anchor->fingerprint) {
    return tx.scroll->anchor->fingerprint;
  }
  return tx.target_anchor ? tx.target_anchor->fingerprint : std::nullopt;
}

// Dart `_writeTapResolutionPayload`.
void put_tap_resolution(const Transaction& tx, const OptString& fingerprint,
                        Value* envelope) {
  const OptString confidence =
      tx.target_anchor ? tx.target_anchor->fingerprint_confidence
                       : std::nullopt;
  if (tx.pre_tap_evidence && non_empty(fingerprint) && non_empty(confidence)) {
    envelope->set("fingerprintConfidence", Value::string(*confidence));
  }
  // Dart `_writeRouteKey`: the route key the fingerprint was hashed under,
  // which a native adapter carries in the anchor's `fingerprintParts`.
  if (tx.sensitive) {
    // BLE-688: the host's key for the marked region when it sent one, else
    // the visible route at gesture time; never the discarded anchor's key, so
    // its presence does not tell a target from a gap.
    if (non_empty(tx.sensitive_route_key)) {
      envelope->set("routeKey", Value::string(*tx.sensitive_route_key));
    } else if (non_empty(tx.origin.route.route)) {
      envelope->set("routeKey", Value::string(*tx.origin.route.route));
    }
    return;
  }
  if (non_empty(fingerprint) && tx.target_anchor) {
    for (const Member& part : tx.target_anchor->fingerprint_parts) {
      if (part.key == "routeKey" && part.value.is_string() &&
          !part.value.as_string().empty()) {
        envelope->set("routeKey", part.value);
        break;
      }
    }
  }
  if (!non_empty(fingerprint) && tx.failure_reason) {
    envelope->set("targetResolutionFailureReason",
                  Value::string(tap_failure_reason_name(*tx.failure_reason)));
  }
}

// Dart `_writeTravelGesturePayload`.
void put_travel(const Transaction& tx, const std::optional<Normalized>& start,
                Value* payload) {
  if (tx.end_position && !tx.sensitive) {
    if (const std::optional<Normalized> end =
            end_point(*tx.end_position, tx.origin.coordinate)) {
      payload->set("endPosition", normalized_json(*end));
      if (start) {
        payload->set("delta",
                     normalized_json({end->x - start->x, end->y - start->y}));
      }
    }
  }
  if (tx.pointer_count > 1) {
    payload->set("pointerCount", Value::integer(tx.pointer_count));
  }
  if (is_zoom(tx.gesture) && tx.scale && !tx.sensitive) {
    payload->set("scale", Value::number(*tx.scale));
  }
}

// Dart `_writeScrollGesturePayload`.
void put_scroll(const Transaction& tx, Value* payload) {
  if (!tx.scroll) return;
  if (!tx.scroll->sensitive && !tx.sensitive) {
    payload->set("startOffset", Value::number(tx.scroll->start_offset));
    payload->set("endOffset", Value::number(tx.scroll->end_offset));
  }
  if (tx.scroll->overscroll_count > 0) {
    payload->set("overscrollCount",
                 Value::integer(tx.scroll->overscroll_count));
  }
}

// Dart `_writePressDuration`: pointer-down to pointer-up on the engine clock;
// omitted when the tap was never released through pointer-up.
void put_press_duration(const Transaction& tx, Value* payload) {
  if (!tx.released_at_ms || *tx.released_at_ms < tx.origin.at_ms) return;
  payload->set("pressDurationMs",
               Value::integer(*tx.released_at_ms - tx.origin.at_ms));
}

Value gesture_payload(const Transaction& tx, bool include_press_duration) {
  Value payload = Value::object();
  // BLE-688: a gesture inside a sensitive region records no position.
  const std::optional<Normalized> start =
      tx.sensitive ? std::nullopt : start_position(tx.origin.coordinate);
  if (start) payload.set("position", normalized_json(*start));
  if (include_press_duration && tx.gesture == Gesture::kTap) {
    put_press_duration(tx, &payload);
  }
  if (tx.gesture == Gesture::kScroll) {
    put_scroll(tx, &payload);
  } else if (tx.gesture != Gesture::kTap) {
    put_travel(tx, start, &payload);
  }
  return payload;
}

}  // namespace

CaptureCoordinate sample_coordinate(Point position,
                                    const FrameProvenance* frame,
                                    const RequestContext& context) {
  CaptureCoordinate coordinate;
  if (!context.boundary) return coordinate;
  // BLE-743: with no surface-compatible frame (the route-settle window, or
  // before any frame) the position comes from the engine's own boundary rect;
  // the gesture still gets no before-frame. A frame of the surface in another
  // boundary generation still reports no position.
  BoundaryRect boundary = *context.boundary;
  if (frame != nullptr) {
    if (frame->pixel_width <= 0 || frame->pixel_height <= 0 ||
        frame->context.boundary_generation != context.boundary_generation) {
      return coordinate;
    }
    if (frame->context.boundary) boundary = *frame->context.boundary;
  }
  if (boundary.width <= 0 || boundary.height <= 0) return coordinate;
  const Point local = position - Point{boundary.x, boundary.y};
  if (local.x < 0 || local.y < 0 || local.x > boundary.width ||
      local.y > boundary.height) {
    return coordinate;  // outside_boundary: never clamped
  }
  coordinate.available = true;
  coordinate.boundary_x = boundary.x;
  coordinate.boundary_y = boundary.y;
  coordinate.boundary_width = boundary.width;
  coordinate.boundary_height = boundary.height;
  coordinate.normalized_x = clamp_unit(local.x / boundary.width);
  coordinate.normalized_y = clamp_unit(local.y / boundary.height);
  return coordinate;
}

Value interaction_data(const Transaction& tx, bool include_press_duration) {
  Value envelope = Value::object();
  envelope.set("interactionSchema", Value::integer(kInteractionSchemaVersion));
  envelope.set("gesture", Value::string(gesture_name(tx.gesture)));
  if (non_empty(tx.origin.route.route)) {
    envelope.set("route", Value::string(*tx.origin.route.route));
  }
  const OptString fingerprint =
      tx.sensitive ? std::nullopt : target_fingerprint(tx);
  if (tx.sensitive) envelope.set("redaction", Value::string("sensitive"));
  if (non_empty(fingerprint)) {
    envelope.set("targetFingerprint", Value::string(*fingerprint));
  }
  if (tx.gesture == Gesture::kTap) {
    put_tap_resolution(tx, fingerprint, &envelope);
  }
  if (tx.gesture == Gesture::kCancelled) return envelope;
  Value payload = gesture_payload(tx, include_press_duration);
  if (!payload.members().empty()) envelope.set("payload", std::move(payload));
  return envelope;
}

Event interaction_event(const Transaction& tx, bool include_press_duration) {
  Event event;
  event.id = tx.id();
  event.at_ms = tx.origin.at_ms;
  event.type = "interaction";
  event.stream = EventStream::kSemantic;
  event.before_frame = tx.origin.before_frame;
  event.after_frame = tx.after_frame;
  // Dart `interactionPublicationTargetAnchor`: only an anchor with identity.
  const std::optional<Anchor>& anchor = publication_anchor(tx);
  if (!tx.sensitive && anchor && (non_empty(anchor->fingerprint) ||
                 non_empty(anchor->canonical_path))) {
    event.anchor = anchor;
  }
  event.data = interaction_data(tx, include_press_duration);
  event.locale = tx.origin.locale;
  return event;
}

}  // namespace engine
}  // namespace tugboat
