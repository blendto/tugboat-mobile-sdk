// Session-local navigator and route-instance ownership (Dart
// `_NavigatorSurfaceRegistry`): the engine maps the adapter's opaque
// navigator and route ids onto `nav-N` and `route-N` (reset per session),
// keeps each navigator's route stack, and answers what a dialog or sheet is
// presented over and which page hosts it. Not part of the C ABI.
#ifndef TUGBOAT_SESSION_ENGINE_NAVIGATOR_REGISTRY_H
#define TUGBOAT_SESSION_ENGINE_NAVIGATOR_REGISTRY_H

#include <cstdint>
#include <map>
#include <optional>
#include <string>
#include <vector>

#include "models.h"
#include "navigation_facts.h"

namespace tugboat {
namespace engine {

// Dart `_RouteSurfaceRecord`: one named-or-typed route on a stack.
struct RouteSurfaceRecord {
  std::string instance_id;
  std::string route;
  bool route_named = false;
  OverlayKind overlay_kind = OverlayKind::kPage;
  std::string navigator_id;
};

// Dart `_RoutePresentationParent`.
struct RoutePresentation {
  std::optional<RouteSurfaceRecord> presented_over;
  std::optional<RouteSurfaceRecord> host_page;
};

class NavigatorRegistry {
 public:
  void clear();

  // Dart `idForNavigator`: `nav-N` for the adapter navigator. On first sight
  // it is numbered first and then its parent, when the adapter names one
  // the engine has not seen. A parent learned later fills in a navigator
  // registered without one; a known parent never changes.
  // [adapter_host_id], when given, is the adapter instance id of the route
  // on the parent that hosts the navigator; the latest one given is kept.
  std::string navigator(const std::string& adapter_id,
                        const OptString& adapter_parent_id,
                        const OptString& adapter_host_id = std::nullopt);
  // The id of an already-seen adapter navigator; never numbers a new one.
  OptString peek_navigator(const std::string& adapter_id) const;
  OptString parent_of(const std::string& navigator_id) const;
  // Whether [ancestor] is [navigator_id] or one of its ancestors.
  bool is_self_or_ancestor(const std::string& ancestor,
                           const std::string& navigator_id) const;

  // Marks activity on [navigator_id] and its ancestors: a stack edit, or a
  // seed for a navigator that already has a stack (it is shown again).
  void touch(const std::string& navigator_id);

  // The deepest visible navigator a tap now lands in (the claim navigator,
  // docs/stateful-engine.md section 8.3), given the visible route's
  // navigator. From the root above [visible], each step goes to the child
  // whose host route is the current navigator's top and that has a stack,
  // the most recently active one where several share that host. When the
  // walk stops above [visible] because the next navigator toward it names
  // no host, the walk starts again from [visible] (an adapter that sends no
  // hosts keeps the visible navigator). Without [visible], nothing.
  OptString claim_navigator(const OptString& visible) const;

  // Dart `idForRoute`: `route-N` for the adapter route instance.
  std::string route_instance(const std::string& adapter_instance_id);
  // Dart `peekRouteId`: the id of an already-seen route instance.
  OptString peek_route_instance(const OptString& adapter_instance_id) const;

  // Stack edits; each returns the stack length (`stackRevision`).
  int64_t push(const std::string& navigator_id,
               const std::string& instance_id);
  int64_t replace_top(const std::string& navigator_id,
                      const std::string& instance_id);
  // Removes `departing` (its last occurrence) or else the top.
  // `skipped` (route-N ids) leave with it: a pop back several screens.
  int64_t pop(const std::string& navigator_id, const OptString& departing,
              const std::vector<std::string>& skipped = {});

  // Drops each of `gone` (route-N ids) from the navigator's stack, wherever it
  // sits, and returns the new revision. An id not on the stack is ignored.
  int64_t remove(const std::string& navigator_id,
                 const std::vector<std::string>& gone);
  OptString top(const std::string& navigator_id) const;
  bool has_stack(const std::string& navigator_id) const;

  // Dart `remember`: records a route for stack snapshots and presentation.
  void remember(const std::string& instance_id,
                const std::string& navigator_id, const RouteIdentity& identity,
                OverlayKind overlay_kind);

  // Dart `presentationParent`: for a non-page push only.
  std::optional<RoutePresentation> presentation(
      const std::string& navigator_id, const std::string& instance_id,
      OverlayKind overlay_kind, bool is_push) const;

  // The top `limit` remembered routes, bottom to top, and whether the stack
  // is deeper than that.
  std::vector<RouteSurfaceRecord> stack_snapshot(
      const std::string& navigator_id, int64_t limit) const;
  bool stack_truncated(const std::string& navigator_id, int64_t limit) const;

 private:
  const RouteSurfaceRecord* record(const std::string& instance_id) const;
  const RouteSurfaceRecord* page_on_stack(const std::string& navigator_id,
                                          bool skip_top) const;
  const RouteSurfaceRecord* host_page(const std::string& navigator_id) const;
  std::string deepest_from(const std::string& navigator_id) const;
  int64_t activity(const std::string& navigator_id) const;

  std::map<std::string, std::string> navigator_ids_;  // adapter id -> nav-N
  std::map<std::string, OptString> parents_;          // nav-N -> parent
  // nav-N -> the adapter instance id of its host route; resolved when read,
  // so naming a host never numbers a route.
  std::map<std::string, std::string> hosts_;
  std::map<std::string, int64_t> activity_;  // nav-N -> last touch
  int64_t activity_seq_ = 0;
  std::map<std::string, std::vector<std::string>> stacks_;
  std::map<std::string, std::string> route_ids_;      // adapter id -> route-N
  std::map<std::string, RouteSurfaceRecord> records_;
  int64_t navigator_seq_ = 0;
  int64_t route_seq_ = 0;
};

}  // namespace engine
}  // namespace tugboat

#endif  // TUGBOAT_SESSION_ENGINE_NAVIGATOR_REGISTRY_H
