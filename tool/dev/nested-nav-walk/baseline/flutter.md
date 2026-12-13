flutter: session session-66faa439-0c41-4b12-92e2-5c44e162207e (baseline run 1)

Taps: 8. Tap-caused route_change: 11, with causeEventId: 4.

| Step | Case | Tap screen (navigator) | Tap route / key | Change | Changed navigator | Relation | Cause | dt ms |
|---|---|---|---|---|---|---|---|---|
| 1 | same navigator | home_list (home) | home_list / home_list | route_push home_detail | home (nav-0) | same | linked | 1672 |
| 2 | same navigator | home_detail (home) | home_detail / home_detail | route_pop home_list | home (nav-0) | same | linked | 1645 |
| 3 | child to parent | home_list (home) | home_list / home_list | route_push paywall | root (nav-2) | ancestor | **none** | 1633 |
| 4 | same navigator | paywall (root) | paywall / paywall | route_pop tabs | root (no routeStack) | same | linked | 1617 |
| 5 | tab tap after returning from a root-level screen | tabs (root) | tabs / tabs | route_push tab_profile | tabs (nav-1) | descendant | **none** | 1654 |
| 5 | tab tap after returning from a root-level screen | tabs (root) | tabs / tabs | route_push profile_main | profile (nav-3) | descendant | **none** | 1691 |
| 6 | tab switch from inside a tab | profile_main (profile) | profile_main / profile_main | route_push tab_home | tabs (nav-1) | ancestor | **none** | 1606 |
| 6 | tab switch from inside a tab | profile_main (profile) | profile_main / profile_main | route_push home_list | home (nav-4) | sibling | **none** | 1643 |
| 7 | sibling (tap in the home stack, change in the profile stack) | home_list (home) | home_list / home_list | route_push tab_profile | tabs (nav-1) | ancestor | **none** | 1623 |
| 7 | sibling (tap in the home stack, change in the profile stack) | home_list (home) | home_list / home_list | route_push profile_detail | profile (nav-5) | sibling | **none** | 1654 |
| 8 | same navigator | profile_detail (profile) | profile_detail / profile_detail | route_pop profile_main | profile (nav-5) | same | linked | 1602 |

session_start posts: 1; route_change with navigation session_start: 1
Route changes before the first tap:
- session_start home_list on home (nav-0) at 19 ms
First route of a navigator recorded as route_push (BLE-928): 5
- paywall on root (nav-2) at 14891 ms, step 3
- tab_profile on tabs (nav-1) at 24609 ms, step 5
- profile_main on profile (nav-3) at 24646 ms, step 5
- home_list on home (nav-4) at 29626 ms, step 6
- profile_detail on profile (nav-5) at 34935 ms, step 7
