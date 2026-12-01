package org.telegram.android.ui

import androidx.compose.animation.AnimatedContent
import androidx.compose.animation.core.tween
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.animation.slideInHorizontally
import androidx.compose.animation.togetherWith
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import org.telegram.android.data.ChatItem
import org.telegram.android.data.DemoData
import org.telegram.android.theme.TelegramTheme
import org.telegram.android.ui.navigation.Tab
import org.telegram.android.ui.navigation.TelegramTabBar
import org.telegram.android.ui.navigation.tabBarBottomInset
import org.telegram.android.ui.screens.CallListScreen
import org.telegram.android.ui.screens.ChatListScreen
import org.telegram.android.ui.screens.ChatScreen
import org.telegram.android.ui.screens.ContactsScreen
import org.telegram.android.ui.screens.SettingsScreen

/**
 * `TelegramRootController`: the root tabs (Chats, Calls, Settings) with screens pushed over
 * them. Contacts has no tab — it is pushed from Settings, exactly as `openContacts()` does.
 */
private sealed interface Route {
    data class Chat(val chat: ChatItem) : Route
    data object Contacts : Route
}

/** `NavigationController`'s push: the new screen slides in over the old one. */
private const val PUSH_DURATION_MS = 280

@Composable
fun RootView() {
    val palette = TelegramTheme.palette
    var tab by remember { mutableStateOf(Tab.Chats) }
    var stack by remember { mutableStateOf<List<Route>>(emptyList()) }

    val push: (Route) -> Unit = { stack = stack + it }
    val pop: () -> Unit = { stack = stack.dropLast(1) }
    val bottomInset = tabBarBottomInset()

    Box(modifier = Modifier.fillMaxSize().background(palette.chatListBackground)) {
        when (val top = stack.lastOrNull()) {
            null -> {
                // The bar floats over the content, as the iOS 27 platter does: the screens fill
                // the window and scroll beneath it, reserving the bar's height as bottom padding.
                Box(modifier = Modifier.fillMaxSize()) {
                    when (tab) {
                        Tab.Chats -> ChatListScreen(
                            chats = DemoData.chats,
                            bottomInset = bottomInset,
                            onOpenChat = { push(Route.Chat(it)) },
                            onCompose = {},
                            onEdit = {},
                        )
                        Tab.Calls -> CallListScreen(
                            calls = DemoData.calls,
                            bottomInset = bottomInset,
                            onBack = {},
                            onNewCall = {},
                        )
                        Tab.Settings -> SettingsScreen(
                            bottomInset = bottomInset,
                            onOpenSavedMessages = { push(Route.Chat(DemoData.chats.first())) },
                            onOpenContacts = { push(Route.Contacts) },
                            onOpenCalls = { tab = Tab.Calls },
                        )
                    }
                    TelegramTabBar(
                        selected = tab,
                        badges = mapOf(Tab.Chats to DemoData.chats.sumOf { it.unreadCount }),
                        modifier = Modifier.align(Alignment.BottomCenter),
                        onSelect = { tab = it },
                    )
                }
            }
            is Route.Chat -> AnimatedContent(
                targetState = top,
                transitionSpec = {
                    (slideInHorizontally(tween(PUSH_DURATION_MS)) { it } + fadeIn(tween(PUSH_DURATION_MS)))
                        .togetherWith(fadeOut(tween(PUSH_DURATION_MS / 4)))
                },
                label = "push",
            ) { route ->
                ChatScreen(
                    chat = route.chat,
                    onBack = pop,
                    onProfile = {},
                )
            }
            is Route.Contacts -> AnimatedContent(
                targetState = top,
                transitionSpec = {
                    (slideInHorizontally(tween(PUSH_DURATION_MS)) { it } + fadeIn(tween(PUSH_DURATION_MS)))
                        .togetherWith(fadeOut(tween(PUSH_DURATION_MS / 4)))
                },
                label = "push",
            ) {
                ContactsScreen(onBack = pop)
            }
        }
    }
}
