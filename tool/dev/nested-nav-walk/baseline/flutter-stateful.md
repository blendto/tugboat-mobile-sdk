flutter-stateful: session session-dbe60921-e944-49b9-87c4-1b7137e64a54 (baseline run 1 of 2; run 2 gave the same rows)

Walk valid: every step has one tap, and every tagged tap hit its step's button.
Taps: 8. Tap-caused route_change: 7: linked 5, none 2, other 0. Attributed to an earlier step by their cause (late): 0.
Steps with no route_change: 6.

| Step | Case | Tap screen (navigator) | Tap route / key | Change | Changed navigator | Relation | Cause | dt ms |
|---|---|---|---|---|---|---|---|---|
| 1 | same navigator | home_list (home) | home_list / home_list | route_push home_detail | home (nav-0) | same | linked | 1932 |
| 2 | same navigator | home_detail (home) | home_detail / home_detail | route_pop home_list | home (nav-0) | same | linked | 1628 |
| 3 | child to parent | home_list (home) | home_list / home_list | route_push paywall | root (nav-1) | ancestor | **none** | 1612 |
| 4 | same navigator | paywall (root) | paywall / paywall | route_pop tabs | root (no routeStack) | same | linked | 1643 |
| 5 | tab tap after returning from a root-level screen | tabs (root) | tabs / tabs | route_push profile_main | profile (nav-2) | descendant | **none** | 1693 |
| 7 | sibling (tap in the home stack, change in the profile stack) | home_list (home) | profile_main / profile_main | route_push profile_detail | profile (nav-2) | sibling | linked | 1625 |
| 8 | same navigator | profile_detail (profile) | profile_detail / profile_detail | route_pop profile_main | profile (nav-2) | same | linked | 1672 |

session_start posts: 1; route_change with navigation session_start: 1
Route changes before the first tap:
- session_start home_list on home (nav-0) at 23 ms
First route of a navigator recorded as route_push (BLE-928): 2
- paywall on root (nav-1) at 14923 ms, step 3
- profile_main on profile (nav-2) at 24066 ms, step 5
