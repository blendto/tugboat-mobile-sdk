flutter: session session-2c54eacd-2686-403e-8dad-94eeb44371b3 (baseline run 1 of 2; run 2 gave the same rows)

Walk valid: every step has one tap, and every tagged tap hit its step's button.
Taps: 8. Tap-caused route_change: 11: linked 4, none 7, other 0. Attributed to an earlier step by their cause (late): 0.

| Step | Case | Tap screen (navigator) | Tap route / key | Change | Changed navigator | Relation | Cause | dt ms |
|---|---|---|---|---|---|---|---|---|
| 1 | same navigator | home_list (home) | home_list / home_list | route_push home_detail | home (nav-0) | same | linked | 1701 |
| 2 | same navigator | home_detail (home) | home_detail / home_detail | route_pop home_list | home (nav-0) | same | linked | 1638 |
| 3 | child to parent | home_list (home) | home_list / home_list | route_push paywall | root (nav-2) | ancestor | **none** | 1665 |
| 4 | same navigator | paywall (root) | paywall / paywall | route_pop tabs | root (no routeStack) | same | linked | 1615 |
| 5 | tab tap after returning from a root-level screen | tabs (root) | tabs / tabs | route_push tab_profile | tabs (nav-1) | descendant | **none** | 1615 |
| 5 | tab tap after returning from a root-level screen | tabs (root) | tabs / tabs | route_push profile_main | profile (nav-3) | descendant | **none** | 1667 |
| 6 | tab switch from inside a tab | profile_main (profile) | profile_main / profile_main | route_push tab_home | tabs (nav-1) | ancestor | **none** | 1636 |
| 6 | tab switch from inside a tab | profile_main (profile) | profile_main / profile_main | route_push home_list | home (nav-4) | sibling | **none** | 1690 |
| 7 | sibling (tap in the home stack, change in the profile stack) | home_list (home) | home_list / home_list | route_push tab_profile | tabs (nav-1) | ancestor | **none** | 1640 |
| 7 | sibling (tap in the home stack, change in the profile stack) | home_list (home) | home_list / home_list | route_push profile_detail | profile (nav-5) | sibling | **none** | 1678 |
| 8 | same navigator | profile_detail (profile) | profile_detail / profile_detail | route_pop profile_main | profile (nav-5) | same | linked | 1684 |

session_start posts: 1; route_change with navigation session_start: 1
Route changes before the first tap:
- session_start home_list on home (nav-0) at 28 ms
First route of a navigator recorded as route_push (BLE-928): 5
- paywall on root (nav-2) at 14480 ms, step 3
- tab_profile on tabs (nav-1) at 24460 ms, step 5
- profile_main on profile (nav-3) at 24512 ms, step 5
- home_list on home (nav-4) at 29836 ms, step 6
- profile_detail on profile (nav-5) at 34817 ms, step 7
