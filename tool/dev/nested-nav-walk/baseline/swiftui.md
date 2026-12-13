swiftui: session session-a91b66a4-7789-4ddc-82cd-95ae9aa72e8a (baseline run 1)

Taps: 8. Tap-caused route_change: 7, with causeEventId: 3.
Steps with no route_change: 6.

| Step | Case | Tap screen (navigator) | Tap route / key | Change | Changed navigator | Relation | Cause | dt ms |
|---|---|---|---|---|---|---|---|---|
| 1 | same navigator | home_list (home) | home_list / home_list | route_push home_detail | home (nav-1) | same | linked | 1500 |
| 2 | same navigator | home_detail (home) | home_detail / home_detail | route_pop home_list | home (nav-1) | same | linked | 1476 |
| 3 | child to parent | home_list (home) | home_list / home_list | route_push paywall | root (nav-0) | ancestor | **none** | 1461 |
| 4 | same navigator | paywall (root) | paywall / paywall | route_pop tabs | root (nav-0) | same | linked | 2002 |
| 5 | tab tap after returning from a root-level screen | tabs (root) | tabs / home_list | route_push profile_main | profile (nav-2) | descendant | **none** | 1148 |
| 7 | sibling (tap in the home stack, change in the profile stack) | home_list (home) | profile_main / home_list | route_pop profile_main | profile (nav-2) | sibling | **none** | 1471 |
| 8 | same navigator | profile_detail (profile) | profile_main / tabs | route_push profile_main | profile (nav-3) | same | **none** | 1119 |

session_start posts: 1; route_change with navigation session_start: 0
Route changes before the first tap:
- route_push tabs on root (nav-0) at 1142 ms
- route_push home_list on home (nav-1) at 1168 ms
First route of a navigator recorded as route_push (BLE-928): 4
- tabs on root (nav-0) at 1142 ms, step None
- home_list on home (nav-1) at 1168 ms, step None
- profile_main on profile (nav-2) at 25668 ms, step 5
- profile_main on profile (nav-3) at 38697 ms, step 8
