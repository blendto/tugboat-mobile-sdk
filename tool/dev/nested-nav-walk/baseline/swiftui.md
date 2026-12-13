swiftui: session session-85144b03-432a-419a-8457-0b01d643b038 (baseline run 1 of 2; run 2 gave the same rows)

Walk valid: every step has one tap, and every tagged tap hit its step's button.
Taps without a tag (not checked): step 5.
Taps: 8. Tap-caused route_change: 7: linked 3, none 4, other 0. Attributed to an earlier step by their cause (late): 0.
Steps with no route_change: 6.

| Step | Case | Tap screen (navigator) | Tap route / key | Change | Changed navigator | Relation | Cause | dt ms |
|---|---|---|---|---|---|---|---|---|
| 1 | same navigator | home_list (home) | home_list / home_list | route_push home_detail | home (nav-1) | same | linked | 1475 |
| 2 | same navigator | home_detail (home) | home_detail / home_detail | route_pop home_list | home (nav-1) | same | linked | 1455 |
| 3 | child to parent | home_list (home) | home_list / home_list | route_push paywall | root (nav-0) | ancestor | **none** | 1467 |
| 4 | same navigator | paywall (root) | paywall / paywall | route_pop tabs | root (nav-0) | same | linked | 2006 |
| 5 | tab tap after returning from a root-level screen | tabs (root) | tabs / home_list | route_push profile_main | profile (nav-2) | descendant | **none** | 1116 |
| 7 | sibling (tap in the home stack, change in the profile stack) | home_list (home) | profile_main / home_list | route_pop profile_main | profile (nav-2) | sibling | **none** | 1490 |
| 8 | same navigator | profile_detail (profile) | profile_main / tabs | route_push profile_main | profile (nav-3) | same | **none** | 1122 |

session_start posts: 1; route_change with navigation session_start: 0
Route changes before the first tap:
- route_push tabs on root (nav-0) at 1270 ms
- route_push home_list on home (nav-1) at 1328 ms
First route of a navigator recorded as route_push (BLE-928): 4
- tabs on root (nav-0) at 1270 ms, step None
- home_list on home (nav-1) at 1328 ms, step None
- profile_main on profile (nav-2) at 25837 ms, step 5
- profile_main on profile (nav-3) at 38892 ms, step 8
