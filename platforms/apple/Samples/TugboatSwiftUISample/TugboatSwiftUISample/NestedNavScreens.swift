import SwiftUI
import Tugboat

/// Nested navigators for the cross-navigator claim walk
/// (`tool/dev/nested-nav-walk`, BLE-926), shown in place of Home with
/// `-TugboatNestedNav YES` (iOS 16+):
///
/// - the root navigator `swiftui-screens`: the `tabs` screen and the
///   `paywall`, a full-screen cover over the tabs (a route on the root,
///   as the presenting navigator);
/// - a `TabView` inside `tabs`, whose tabs each hold a `NavigationStack`
///   that is its own navigator (`.tugboatNavigator("home")`,
///   `.tugboatNavigator("profile")`, nested in the root and hosted by
///   `tabs`): `home_list`/`home_detail` and `profile_main`/`profile_detail`.
///
/// Buttons carry accessibility identifiers for the XCUITest walk
/// (`NestedNavWalkUITests`).
@available(iOS 16.0, *)
struct NestedNavRoot: View {
  enum Tab: Hashable { case home, profile }

  @State private var tab = Tab.home
  @State private var homePath: [String] = []
  @State private var profilePath: [String] = []
  @State private var paywall = false

  var body: some View {
    TabView(selection: $tab) {
      NavigationStack(path: $homePath) {
        NestedNavScreen(name: "home_list", actions: [
          .init(title: "Open item", id: "home_open_item") { homePath.append("home_detail") },
          .init(title: "Open paywall", id: "home_open_paywall") { paywall = true },
          .init(title: "Show in Profile", id: "home_show_in_profile") {
            tab = .profile
            profilePath.append("profile_detail")
          },
        ])
        .navigationDestination(for: String.self) { name in
          NestedNavScreen(name: name, actions: [
            .init(title: "Back from \(name)", id: "\(name)_back") { homePath.removeLast() },
          ])
        }
      }
      .tugboatNavigator("home")
      .tabItem { Label("Home tab", systemImage: "house") }
      .tag(Tab.home)

      NavigationStack(path: $profilePath) {
        NestedNavScreen(name: "profile_main", actions: [
          .init(title: "Open settings", id: "profile_open_detail") { profilePath.append("profile_detail") },
          .init(title: "Go to Home tab", id: "profile_go_home") { tab = .home },
        ])
        .navigationDestination(for: String.self) { name in
          NestedNavScreen(name: name, actions: [
            .init(title: "Back from \(name)", id: "\(name)_back") { profilePath.removeLast() },
          ])
        }
      }
      .tugboatNavigator("profile")
      .tabItem { Label("Profile tab", systemImage: "person") }
      .tag(Tab.profile)
    }
    .tugboatScreen("tabs")
    .fullScreenCover(isPresented: $paywall) {
      NestedNavScreen(name: "paywall", actions: [
        .init(title: "Close paywall", id: "paywall_close") { paywall = false },
      ])
    }
  }
}

/// One screen (`.tugboatScreen(name)`): its name and a column of buttons,
/// each tagged with its id (also its accessibility identifier).
struct NestedNavScreen: View {
  struct Action {
    let title: String
    let id: String
    let run: () -> Void
  }

  let name: String
  let actions: [Action]

  var body: some View {
    VStack(spacing: 16) {
      Text(name).font(.headline)
      ForEach(actions, id: \.id) { action in
        Button(action.title, action: action.run)
          .buttonStyle(.borderedProminent)
          .tugboatTag(action.id, accessibility: true)
      }
      Spacer()
    }
    .padding()
    .frame(maxWidth: .infinity, maxHeight: .infinity)
    .background(name == "paywall" ? Color.orange.opacity(0.2) : Color(.systemBackground))
    .tugboatScreen(name)
  }
}
