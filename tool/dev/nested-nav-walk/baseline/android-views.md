android-views: session session-18baf396-2bd4-4cbd-80f0-f5da6e8166b2 (baseline run 1)

Taps: 8. Tap-caused route_change: 11, with causeEventId: 4.

| Step | Case | Tap screen (navigator) | Tap route / key | Change | Changed navigator | Relation | Cause | dt ms |
|---|---|---|---|---|---|---|---|---|
| 1 | same navigator | home_list (home) | home_list / home_list | route_replace home_detail | home (nav-3) | same | linked | 1200 |
| 2 | same navigator | home_detail (home) | home_detail / home_detail | route_replace home_list | home (nav-3) | same | linked | 1341 |
| 3 | child to parent | home_list (home) | home_list / home_list | route_push paywall | root (nav-1) | ancestor | **none** | 1195 |
| 4 | same navigator | paywall (root) | paywall / paywall | route_pop tabs | root (nav-1) | same | linked | 1202 |
| 5 | tab tap after returning from a root-level screen | tabs (root) | tabs / tabs | route_replace tab_profile | tabs (nav-2) | descendant | **none** | 1183 |
| 5 | tab tap after returning from a root-level screen | tabs (root) | tabs / tabs | route_push profile_main | profile (nav-4) | descendant | **none** | 1208 |
| 6 | tab switch from inside a tab | profile_main (profile) | profile_main / profile_main | route_replace tab_home | tabs (nav-2) | ancestor | **none** | 1148 |
| 6 | tab switch from inside a tab | profile_main (profile) | profile_main / profile_main | route_push home_list | home (nav-5) | sibling | **none** | 1174 |
| 7 | sibling (tap in the home stack, change in the profile stack) | home_list (home) | home_list / home_list | route_replace tab_profile | tabs (nav-2) | ancestor | **none** | 1147 |
| 7 | sibling (tap in the home stack, change in the profile stack) | home_list (home) | home_list / home_list | route_push profile_detail | profile (nav-6) | sibling | **none** | 1170 |
| 8 | same navigator | profile_detail (profile) | profile_detail / profile_detail | route_replace profile_main | profile (nav-6) | same | linked | 1153 |

session_start posts: 1; route_change with navigation session_start: 0
Route changes before the first tap:
- route_push com.tugboat.sample.NestedNavActivity on activity (nav-0) at 1188 ms
- route_push tabs on root (nav-1) at 1228 ms
- route_push tab_home on tabs (nav-2) at 1257 ms
- route_push home_list on home (nav-3) at 1288 ms
First route of a navigator recorded as route_push (BLE-928): 7
- com.tugboat.sample.NestedNavActivity on activity (nav-0) at 1188 ms, step None
- tabs on root (nav-1) at 1228 ms, step None
- tab_home on tabs (nav-2) at 1257 ms, step None
- home_list on home (nav-3) at 1288 ms, step None
- profile_main on profile (nav-4) at 30809 ms, step 5
- home_list on home (nav-5) at 35029 ms, step 6
- profile_detail on profile (nav-6) at 39327 ms, step 7
