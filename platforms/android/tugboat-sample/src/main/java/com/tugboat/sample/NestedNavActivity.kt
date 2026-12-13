package com.tugboat.sample

import android.graphics.Color
import android.os.Bundle
import android.view.LayoutInflater
import android.view.View
import android.view.ViewGroup
import android.widget.Button
import android.widget.FrameLayout
import android.widget.LinearLayout
import android.widget.TextView
import androidx.fragment.app.Fragment
import androidx.fragment.app.FragmentActivity
import androidx.fragment.app.FragmentContainerView
import com.tugboat.android.tugboatTag

/**
 * Nested fragment navigators, for the cross-navigator claim walk
 * (`tool/dev/nested-nav-walk`, BLE-926). Every navigator is a
 * `FragmentManager`, so `FragmentNavigation` reports each with its
 * `parentNavigatorId`:
 *
 * - root: the activity's `supportFragmentManager`, routes `tabs` and the
 *   `paywall` added over it (back stack);
 * - tabs: the `tabs` fragment's `childFragmentManager`, routes `tab_home`
 *   and `tab_profile` (a tab switch replaces the tab, no back stack);
 * - one stack per tab: the tab fragment's `childFragmentManager`, routes
 *   `home_list`/`home_detail` or `profile_main`/`profile_detail` (a push
 *   is a replace on the back stack).
 *
 * Route keys are the fragment tags. Buttons have unique texts, so a
 * Maestro flow taps them by text.
 */
class NestedNavActivity : FragmentActivity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        val root = FragmentContainerView(this).apply { id = R.id.nested_root_container }
        setContentView(root)
        applySystemBarInsets(root)
        if (savedInstanceState == null) {
            supportFragmentManager.beginTransaction()
                .add(R.id.nested_root_container, TabsFragment(), "tabs")
                .commit()
        }
    }

    /** Pushes the paywall on the root navigator, over the tabs. */
    fun openPaywall() {
        supportFragmentManager.beginTransaction()
            .add(R.id.nested_root_container, PaywallFragment(), "paywall")
            .addToBackStack("paywall")
            .commit()
    }

    /** The tab container: a tab navigator above a bottom bar. */
    class TabsFragment : Fragment() {
        override fun onCreateView(inflater: LayoutInflater, container: ViewGroup?, savedInstanceState: Bundle?): View {
            val context = inflater.context
            val column = LinearLayout(context).apply {
                orientation = LinearLayout.VERTICAL
                setBackgroundColor(Color.WHITE)
                isClickable = true
            }
            column.addView(
                FragmentContainerView(context).apply { id = R.id.nested_tab_container },
                LinearLayout.LayoutParams(LinearLayout.LayoutParams.MATCH_PARENT, 0, 1f),
            )
            val bar = LinearLayout(context).apply { orientation = LinearLayout.HORIZONTAL }
            bar.addView(barButton("Home tab", "tab_bar_home") { switchTo(TAB_HOME) }, LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f))
            bar.addView(barButton("Profile tab", "tab_bar_profile") { switchTo(TAB_PROFILE) }, LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f))
            column.addView(bar)
            return column
        }

        override fun onViewCreated(view: View, savedInstanceState: Bundle?) {
            if (savedInstanceState == null) switchTo(TAB_HOME)
        }

        private fun barButton(text: String, tag: String, onClick: () -> Unit) =
            Button(requireContext()).apply {
                setText(text)
                tugboatTag = tag
                setOnClickListener { onClick() }
            }

        /** Shows [tab]; [openDetail] also pushes the tab's second screen. */
        fun switchTo(tab: String, openDetail: Boolean = false) {
            if (!openDetail && childFragmentManager.findFragmentByTag("tab_$tab") != null) return
            childFragmentManager.beginTransaction()
                .replace(R.id.nested_tab_container, TabRootFragment.create(tab, openDetail), "tab_$tab")
                .commit()
        }
    }

    /** One tab: its own stack navigator. */
    class TabRootFragment : Fragment() {
        private val tab: String get() = requireArguments().getString(ARG_TAB)!!

        override fun onCreateView(inflater: LayoutInflater, container: ViewGroup?, savedInstanceState: Bundle?): View =
            FragmentContainerView(inflater.context).apply { id = R.id.nested_stack_container }

        override fun onViewCreated(view: View, savedInstanceState: Bundle?) {
            if (savedInstanceState != null) return
            val first = if (tab == TAB_HOME) "home_list" else "profile_main"
            childFragmentManager.beginTransaction()
                .add(R.id.nested_stack_container, ScreenFragment.create(first), first)
                .commitNow()
            if (requireArguments().getBoolean(ARG_OPEN_DETAIL)) push(if (tab == TAB_HOME) "home_detail" else "profile_detail")
        }

        /** Pushes [screen] on this tab's stack. */
        fun push(screen: String) {
            childFragmentManager.beginTransaction()
                .replace(R.id.nested_stack_container, ScreenFragment.create(screen), screen)
                .addToBackStack(screen)
                .commit()
        }

        companion object {
            private const val ARG_TAB = "tab"
            private const val ARG_OPEN_DETAIL = "openDetail"

            fun create(tab: String, openDetail: Boolean) = TabRootFragment().apply {
                arguments = Bundle().apply {
                    putString(ARG_TAB, tab)
                    putBoolean(ARG_OPEN_DETAIL, openDetail)
                }
            }
        }
    }

    /** A screen on a tab's stack; its buttons depend on [screen]. */
    class ScreenFragment : Fragment() {
        private val screen: String get() = requireArguments().getString(ARG_SCREEN)!!
        private val tabRoot: TabRootFragment get() = requireParentFragment() as TabRootFragment
        private val tabs: TabsFragment get() = tabRoot.requireParentFragment() as TabsFragment

        override fun onCreateView(inflater: LayoutInflater, container: ViewGroup?, savedInstanceState: Bundle?): View {
            val context = inflater.context
            val column = LinearLayout(context).apply {
                orientation = LinearLayout.VERTICAL
                setPadding(32, 32, 32, 32)
            }
            column.addView(TextView(context).apply { text = screen })
            fun add(text: String, tag: String, onClick: () -> Unit) = column.addView(
                Button(context).apply {
                    setText(text)
                    tugboatTag = tag
                    setOnClickListener { onClick() }
                },
            )
            when (screen) {
                "home_list" -> {
                    add("Open item", "home_open_item") { tabRoot.push("home_detail") }
                    add("Open paywall", "home_open_paywall") { (requireActivity() as NestedNavActivity).openPaywall() }
                    add("Show in Profile", "home_show_in_profile") { tabs.switchTo(TAB_PROFILE, openDetail = true) }
                }
                "profile_main" -> {
                    add("Open settings", "profile_open_detail") { tabRoot.push("profile_detail") }
                    add("Go to Home tab", "profile_go_home") { tabs.switchTo(TAB_HOME) }
                }
                else -> add("Back from $screen", "${screen}_back") { parentFragmentManager.popBackStack() }
            }
            return FrameLayout(context).apply {
                setBackgroundColor(Color.WHITE)
                isClickable = true
                addView(column)
            }
        }

        companion object {
            private const val ARG_SCREEN = "screen"

            fun create(screen: String) = ScreenFragment().apply { arguments = Bundle().apply { putString(ARG_SCREEN, screen) } }
        }
    }

    /** A root-level screen over the tabs. */
    class PaywallFragment : Fragment() {
        override fun onCreateView(inflater: LayoutInflater, container: ViewGroup?, savedInstanceState: Bundle?): View {
            val context = inflater.context
            val column = LinearLayout(context).apply {
                orientation = LinearLayout.VERTICAL
                setPadding(32, 32, 32, 32)
                setBackgroundColor(Color.rgb(0xFF, 0xF3, 0xE0))
                isClickable = true
            }
            column.addView(TextView(context).apply { text = "paywall" })
            column.addView(
                Button(context).apply {
                    text = "Close paywall"
                    tugboatTag = "paywall_close"
                    setOnClickListener { parentFragmentManager.popBackStack() }
                },
            )
            return column
        }
    }

    companion object {
        const val TAB_HOME = "home"
        const val TAB_PROFILE = "profile"
    }
}
