import pathlib
import unittest


ROOT = pathlib.Path(__file__).resolve().parents[2]


def source(path: str) -> str:
    return (ROOT / path).read_text(encoding="utf-8")


class ProfileAccessibilityContractTests(unittest.TestCase):
    def test_premium_status_is_preserved_in_chat_list_and_profile_names(self) -> None:
        chat_list = source("submodules/ChatListUI/Sources/Node/ChatListItem.swift")
        self.assertIn("case .premium:", chat_list)
        self.assertIn("accessibilityCredibilityText = item.presentationData.strings.Premium_Premium", chat_list)
        self.assertIn("result += \", \\(accessibilityCredibilityText)\"", chat_list)

        profile_header = source(
            "submodules/TelegramUI/Components/PeerInfo/PeerInfoScreen/Sources/PeerInfoHeaderNode.swift"
        )
        self.assertIn("case .premium:", profile_header)
        self.assertIn("titleAccessibilityText += \", \\(presentationData.strings.Premium_Premium)\"", profile_header)
        self.assertIn("self.titleNode.accessibilityLabel = titleAccessibilityText", profile_header)

        profile_component = source(
            "submodules/TelegramUI/Components/PeerInfo/ProfileScreen/Sources/ProfileHeaderView.swift"
        )
        self.assertIn("nameAccessibilityLabel += \", \\(strings.Premium_Premium)\"", profile_component)

    def test_affiliate_setup_title_is_exposed_as_a_heading(self) -> None:
        contents = source(
            "submodules/TelegramUI/Components/PeerInfo/AffiliateProgramSetupScreen/Sources/AffiliateProgramSetupScreen.swift"
        )
        self.assertIn("titleView.isAccessibilityElement = true", contents)
        self.assertIn("titleView.accessibilityLabel = titleValue", contents)
        self.assertIn("titleView.accessibilityTraits = .header", contents)

    def test_affiliate_program_row_exposes_its_context_menu(self) -> None:
        rows = source(
            "submodules/TelegramUI/Components/PeerInfo/ProfileScreen/Sources/ProfileBotRows.swift"
        )
        self.assertIn("hasMenu: !interaction.menu.isEmpty", rows)
        self.assertIn("accessibilityMoreLabel: strings.Common_More", rows)
        self.assertIn("hasMenu: hasMenu", rows)
        self.assertIn("accessibilityMoreLabel: accessibilityMoreLabel", rows)

    def test_connected_affiliate_programs_expose_their_long_press_menu(self) -> None:
        list_component = source(
            "submodules/TelegramUI/Components/Stories/PeerListItemComponent/Sources/PeerListItemComponent.swift"
        )
        self.assertIn("accessibilityContextAction", list_component)
        self.assertIn("component.strings.Common_More", list_component)
        self.assertIn("currentComponent.accessibilityContextAction?(currentPeer, self.extractedContainerView)", list_component)

        affiliate_screen = source(
            "submodules/TelegramUI/Components/PeerInfo/AffiliateProgramSetupScreen/Sources/AffiliateProgramSetupScreen.swift"
        )
        self.assertIn("accessibilityContextAction: { peer, sourceView in", affiliate_screen)
        self.assertIn("itemContextAction(peer, sourceView, nil)", affiliate_screen)

    def test_verified_peer_badge_is_announced_in_the_row_value(self) -> None:
        list_component = source(
            "submodules/TelegramUI/Components/Stories/PeerListItemComponent/Sources/PeerListItemComponent.swift"
        )
        self.assertIn("peer.isVerified && !peer.isScam && !peer.isFake", list_component)
        self.assertIn("texts.append(component.strings.VoiceOver_Common_Verified)", list_component)


class StatisticsChartAccessibilityContractTests(unittest.TestCase):
    def test_chart_supports_voiceover_point_selection_and_announces_values(self) -> None:
        chart_view = source("submodules/GraphUI/Sources/ChartView.swift")
        for contract in (
            "self.accessibilityTraits = .adjustable",
            "override func accessibilityIncrement()",
            "override func accessibilityDecrement()",
            "accessibilityDidSelectCoordinateClosure?(CGPoint(x: self.accessibilityPointFraction, y: 0.5))",
        ):
            with self.subTest(contract=contract):
                self.assertIn(contract, chart_view)

        chart_stack = source("submodules/GraphUI/Sources/ChartStackSection.swift")
        self.assertIn("controller.actualChartsCollection.chartValues.map(\\.name)", chart_stack)
        self.assertIn("manual: false", chart_stack)
        self.assertIn("viewModel.values.filter(\\.visible)", chart_stack)
        self.assertIn("updateAccessibilityValue", chart_stack)


class RootNavigationAccessibilityContractTests(unittest.TestCase):
    def test_tab_bar_follows_active_screen_in_voiceover_order(self) -> None:
        controller = source("submodules/TabBarUI/Sources/TabBarContollerNode.swift")
        self.assertIn("override var accessibilityElements: [Any]?", controller)
        self.assertIn("accessibilityElementsProvider", controller)
        self.assertLess(
            controller.index("elements.append(contentView)"),
            controller.index("elements.append(tabBarView)"),
        )


class MessageRendererContractTests(unittest.TestCase):
    def test_all_top_level_renderers_use_shared_accessibility_data(self) -> None:
        renderers = (
            "submodules/TelegramUI/Components/Chat/ChatMessageBubbleItemNode/Sources/ChatMessageBubbleItemNode.swift",
            "submodules/TelegramUI/Components/Chat/ChatMessageStickerItemNode/Sources/ChatMessageStickerItemNode.swift",
            "submodules/TelegramUI/Components/Chat/ChatMessageAnimatedStickerItemNode/Sources/ChatMessageAnimatedStickerItemNode.swift",
            "submodules/TelegramUI/Components/Chat/ChatMessageInstantVideoItemNode/Sources/ChatMessageInstantVideoItemNode.swift",
        )
        for renderer in renderers:
            with self.subTest(renderer=renderer):
                contents = source(renderer)
                self.assertIn("ChatMessageAccessibilityData(item:", contents)
                self.assertIn("updateAccessibilityData", contents)

    def test_shared_contract_assigns_required_properties(self) -> None:
        contents = source(
            "submodules/TelegramUI/Components/Chat/ChatMessageItemView/Sources/ChatMessageItemView.swift"
        )
        for assignment in (
            "accessibilityNode.accessibilityLabel = accessibilityData.label",
            "accessibilityNode.accessibilityValue = accessibilityData.value",
            "accessibilityNode.accessibilityHint = accessibilityData.hint",
            "accessibilityNode.accessibilityTraits = accessibilityData.traits",
            "accessibilityNode.accessibilityIdentifier = \"message.",
            "accessibilityNode.accessibilityCustomActions",
        ):
            with self.subTest(assignment=assignment):
                self.assertIn(assignment, contents)

    def test_shared_contract_exposes_message_actions(self) -> None:
        contents = source(
            "submodules/TelegramUI/Components/Chat/ChatMessageItemView/Sources/ChatMessageItemView.swift"
        )
        for action in (".reply", ".react", ".options", ".copy", ".forward", ".delete"):
            with self.subTest(action=action):
                self.assertIn(f"case {action}:", contents)

    def test_shared_contract_covers_media_reply_and_message_states(self) -> None:
        contents = source(
            "submodules/TelegramUI/Components/Chat/ChatMessageItemView/Sources/ChatMessageItemView.swift"
        )
        media_contracts = (
            "TelegramMediaImage",
            "file.isInstantVideo",
            ".Sticker(",
            ".Audio(",
            ".Video(",
            "TelegramMediaWebpage",
            "TelegramMediaContact",
            "TelegramMediaPoll",
        )
        state_contracts = (
            "VoiceOver_Chat_Selected",
            "traits.insert(.selected)",
            "VoiceOver_Chat_Sending",
            "VoiceOver_Chat_Failed",
            "Conversation_ChecksTooltip_Read",
            "Conversation_ChecksTooltip_Delivered",
            "VoiceOver_Chat_NotPlayedByRecipient",
            "VoiceOver_Chat_PlayedByRecipient",
            "ReplyMessageAttribute",
            "VoiceOver_Chat_ReplyingToMessage",
            ".navigateToReply(replyMessageId)",
        )
        for contract in media_contracts + state_contracts:
            with self.subTest(contract=contract):
                self.assertIn(contract, contents)

        fallback_contents = source(
            "submodules/ChatListUI/Sources/Node/ChatListItemStrings.swift"
        )
        for media_type in (
            "TelegramMediaPaidContent",
            "TelegramMediaMap",
            "TelegramMediaGame",
            "TelegramMediaInvoice",
            "TelegramMediaAction",
            "TelegramMediaStory",
            "TelegramMediaGiveaway",
            "TelegramMediaGiveawayResults",
        ):
            with self.subTest(media_type=media_type):
                self.assertIn(media_type, fallback_contents)


class ChatNavigationContractTests(unittest.TestCase):
    def test_chat_history_navigation_button_has_one_accessibility_activation_override(self) -> None:
        button = source("submodules/TelegramUI/Sources/ChatHistoryNavigationButtonNode.swift")
        self.assertEqual(button.count("override func accessibilityActivate() -> Bool"), 1)

    def test_voiceover_escape_returns_through_navigation_and_inline_topics(self) -> None:
        base_controller = source(
            "submodules/TelegramBaseController/Sources/TelegramBaseController.swift"
        )
        self.assertIn("override open func accessibilityPerformEscape() -> Bool", base_controller)
        self.assertIn("navigationController.topViewController === self", base_controller)
        self.assertIn("navigationController.popViewController(animated: true)", base_controller)

        chat_list = source(
            "submodules/TelegramUI/Components/ChatList/ChatListV2Screen/Sources/ChatListV2Screen.swift"
        )
        escape = chat_list[chat_list.index("override public func accessibilityPerformEscape() -> Bool"):]
        self.assertIn("if self.inlineChatListLocation != nil", escape)
        self.assertIn("self.setInlineChatList(location: nil)", escape)
        self.assertIn("navigationController.popViewController(animated: true)", escape)

    def test_forum_tabs_are_exposed_as_localized_accessible_controls(self) -> None:
        panel = source(
            "submodules/TelegramUI/Components/Chat/ChatSideTopicsPanel/Sources/ChatSideTopicsPanel.swift"
        )
        for contract in (
            "private class AccessibilityTabView: UIView",
            "override func accessibilityActivate() -> Bool",
            "self.accessibilityLabel = label",
            "self.accessibilityValue = value",
            "traits.insert(.selected)",
            "forum.topic.\\(peerId.toInt64())",
            "forum.allTopics",
            "VoiceOver_Chat_UnreadMessages",
            "strings.Chat_ContextViewAsTopics",
        ):
            with self.subTest(contract=contract):
                self.assertIn(contract, panel)

        navigation = source("submodules/TelegramUI/Sources/NavigateToChatController.swift")
        self.assertIn("viewForumAsMessages = .single(true)", navigation)

        row_actions = source(
            "submodules/TelegramUI/Components/ChatList/ChatListV2Screen/Sources/ChatListV2ScreenRowActions.swift"
        )
        self.assertIn("channel.flags.contains(.displayForumAsTabs)", row_actions)

    def test_history_supports_voiceover_scroll_and_stable_message_focus(self) -> None:
        list_view = source("submodules/Display/Source/ListView.swift")
        self.assertIn(
            "override open func accessibilityScroll(_ direction: UIAccessibilityScrollDirection) -> Bool",
            list_view,
        )
        self.assertIn("self.rotated ? .up : .down", list_view)
        self.assertIn("UIAccessibility.Notification.pageScrolled", list_view)

        history = source("submodules/TelegramUI/Sources/ChatHistoryListNode.swift")
        for contract in (
            "accessibilityFocusedMessageId",
            "accessibilityContainsFocus()",
            "restoreAccessibilityFocus()",
        ):
            self.assertIn(contract, history)

    def test_core_list_chat_backend_handles_voiceover_page_scroll(self) -> None:
        backend = source(
            "submodules/TelegramUI/Components/Chat/ChatHistoryListViewBackend/Sources/CoreListChatHistoryBackend.swift"
        )
        self.assertEqual(
            backend.count("override func accessibilityScroll(_ direction: UIAccessibilityScrollDirection) -> Bool"),
            1,
        )
        for contract in (
            "override func accessibilityScroll(_ direction: UIAccessibilityScrollDirection) -> Bool",
            "self.scrollWithDirection(scrollDirection, distance: distance, limitToPreloadMargin: false)",
            "coreListContainsAccessibilityFocus(itemNode.view)",
            "frame.intersects(focusedFrame)",
            "firstAccessibilityElement(in: itemNode.view)",
            "UIAccessibility.post(notification: .layoutChanged, argument: element)",
            "UIAccessibility.post(notification: .pageScrolled, argument: scrollStatus)",
            "if !didPostPageScrolled",
            "let scrollStatus = firstVisibleIndex.map",
            "self.accessibilityPageScrolledString?",
            "self.loadedIndex(of: itemNode)",
        ):
            self.assertIn(contract, backend)
        self.assertIn("limitToPreloadMargin: false", backend)

    def test_chat_title_exposes_peer_presence_and_profile_activation(self) -> None:
        title = source("submodules/TelegramUI/Components/ChatTitleView/Sources/ChatTitleComponent.swift")
        activity_state = source("submodules/ChatTitleActivityNode/Sources/ChatTitleActivityNode.swift")
        for state in (
            ".info(text, _)",
            ".typingText(text, _)",
            ".uploading(text, _)",
            ".recordingVoice(text, _)",
            ".recordingVideo(text, _)",
            ".playingGame(text, _)",
            ".choosingSticker(text, _)",
            ".interactingWithEmoji(text, _)",
        ):
            self.assertIn(state, activity_state)
        self.assertIn("self.accessibilityLabel = accessibilityText", title)
        self.assertIn("self.accessibilityValue = state.string", title)
        self.assertIn("if onlineCount > 0", title)
        self.assertIn("onlineMemberCount > 0", title)
        self.assertIn("titleView.isAccessibilityElement = true", title)
        self.assertIn("titleView.accessibilityTraits = .button", title)
        self.assertIn("public override func accessibilityActivate() -> Bool", title)
        self.assertIn("component.tapped()", title)

        legacy_title = source("submodules/TelegramUI/Components/ChatTitleView/Sources/ChatTitleView.swift")
        self.assertIn("self.accessibilityValue = state.string", legacy_title)
        self.assertIn("if onlineCount > 0", legacy_title)
        self.assertIn("onlineMemberCount > 0", legacy_title)

        profile_header = source(
            "submodules/TelegramUI/Components/PeerInfo/PeerInfoScreen/Sources/PeerInfoHeaderNode.swift"
        )
        self.assertIn("self.subtitleNode.accessibilityLabel = subtitleStringText", profile_header)
        self.assertIn("self.subtitleNode.isAccessibilityElement = !subtitleIsButton", profile_header)

    def test_chat_side_list_close_control_is_actionable_and_hidden_when_closed(self) -> None:
        panel = source(
            "submodules/TelegramUI/Components/Chat/ChatSideListPanel/Sources/ChatSideListPanelNode.swift"
        )
        for contract in (
            "final class ChatSideListCloseAccessibilityNode: ASDisplayNode",
            "override func accessibilityActivate() -> Bool",
            "requestClose()",
            "self.stripNode.view.isAccessibilityElement = hasStrip && openFraction > 0.0",
        ):
            self.assertIn(contract, panel)

        controller = source("submodules/TelegramUI/Sources/Chat/ChatControllerSideList.swift")
        self.assertIn("self.sideListOpenFraction > 0.0", controller)
        self.assertIn("self.presentationData.strings.Chat_SideList_Close", controller)
        self.assertIn("self.presentationData.strings.Chat_SideList_Open", controller)

    def test_input_exposes_stable_hit_target_and_screen_frame(self) -> None:
        contents = source(
            "submodules/TelegramUI/Components/Chat/ChatTextInputPanelNode/Sources/ChatTextInputPanelNode.swift"
        )
        for contract in (
            'accessibilityIdentifier = "chat.input"',
            "inputHitTestSlop",
            "UIAccessibility.convertToScreenCoordinates",
            "accessibilityRespondsToUserInteraction = true",
            "UIAccessibility.post(notification: .layoutChanged, argument: new.inputView)",
        ):
            self.assertIn(contract, contents)


class FocusPersistenceContractTests(unittest.TestCase):
    def test_transaction_lists_restore_only_existing_stable_ids(self) -> None:
        owners = (
            "submodules/TelegramUI/Components/Chat/ChatHistorySearchContainerNode/Sources/ChatHistorySearchContainerNode.swift",
            "submodules/ChatListUI/Sources/ChatListSearchListPaneNode.swift",
            "submodules/ContactListUI/Sources/ContactListNode.swift",
            "submodules/ContactListUI/Sources/ContactsSearchContainerNode.swift",
            "submodules/ContactListUI/Sources/InviteContactsControllerNode.swift",
            "submodules/TelegramUI/Components/AttachmentFileController/Sources/AttachmentFileSearchItem.swift",
            "submodules/TelegramUI/Components/ChatEntityKeyboardInputNode/Sources/StickerPaneSearchContentNode.swift",
            "submodules/TelegramUI/Components/GroupStickerPackSetupController/Sources/GroupStickerSearchContainerNode.swift",
            "submodules/TelegramUI/Components/PeerInfo/PeerInfoVisualMediaPaneNode/Sources/GiftsListView.swift",
            "submodules/TelegramUI/Components/PeerInfo/PeerInfoPanes/Sources/Panes/PeerInfoMembersPane.swift",
            "submodules/TelegramUI/Components/PeerInfo/PeerInfoPanes/Sources/Panes/PeerInfoRecommendedPeersPane.swift",
        )
        for owner in owners:
            with self.subTest(owner=owner):
                contents = source(owner)
                self.assertIn("accessibilityElementIsFocused", contents)
                self.assertIn("UIAccessibility.post(notification: .layoutChanged", contents)

        groups_in_common = source(
            "submodules/TelegramUI/Components/PeerInfo/PeerInfoPanes/Sources/Panes/PeerInfoGroupsInCommonPaneNode.swift"
        )
        self.assertIn("accessibilityItemNodeDidBecomeFocused", groups_in_common)
        self.assertIn("override public func accessibilityScroll", groups_in_common)
        self.assertIn("VoiceOver_ScrollStatus", groups_in_common)

        sticker_search = source(
            "submodules/TelegramUI/Components/GroupStickerPackSetupController/Sources/GroupStickerSearchContainerNode.swift"
        )
        self.assertIn("listNode.forEachVisibleItemNode", sticker_search)
        self.assertIn("groupStickerSearchAccessibilityElementIsFocused", sticker_search)
        self.assertNotIn(".visibleItemNodes()", sticker_search)

        history = source("submodules/TelegramUI/Sources/ChatHistoryListNode.swift")
        self.assertIn("accessibilityContainsFocus()", history)
        self.assertIn("restoreAccessibilityFocus()", history)
        self.assertIn("accessibilityFocusedMessageId", history)

        sticker_item = source(
            "submodules/FeaturedStickersScreen/Sources/StickerPaneSearchStickerItem.swift"
        )
        self.assertIn('accessibilityIdentifier = "sticker.', sticker_item)
        self.assertIn("override func accessibilityActivate() -> Bool", sticker_item)

    def test_peer_info_gif_pane_has_one_accessibility_activation_override(self) -> None:
        pane = source(
            "submodules/TelegramUI/Components/PeerInfo/PeerInfoPanes/Sources/Panes/PeerInfoGifPaneNode.swift"
        )
        self.assertEqual(pane.count("override func accessibilityActivate() -> Bool"), 1)
        self.assertIn("self.interaction.toggleSelection(item.message.id", pane)
        self.assertIn("return self.activateMedia()", pane)


class ModalContractTests(unittest.TestCase):
    def test_shared_modal_controllers_enforce_complete_contract(self) -> None:
        controllers = (
            "submodules/Display/Source/AlertController.swift",
            "submodules/Display/Source/ActionSheetController.swift",
            "submodules/TelegramUI/Components/ContextControllerImpl/Sources/ContextControllerImpl.swift",
            "submodules/TelegramUI/Components/ContextControllerImpl/Sources/PeekController.swift",
            "submodules/TelegramUI/Components/ContextControllerImpl/Sources/PinchController.swift",
        )
        for controller in controllers:
            with self.subTest(controller=controller):
                contents = source(controller)
                self.assertIn("accessibilityPerformEscape", contents)
                self.assertIn("restoreAccessibilityFocus", contents)

        share_screen = source("submodules/TelegramUI/Components/ShareScreen/Sources/ShareScreen.swift")
        self.assertIn("self.accessibilityViewIsModal = true", share_screen)

    def test_modal_nodes_contain_voiceover_traversal(self) -> None:
        node_sources = (
            "submodules/Display/Source/AlertControllerNode.swift",
            "submodules/Display/Source/ActionSheetControllerNode.swift",
            "submodules/TelegramUI/Components/ShareScreen/Sources/ShareScreen.swift",
            "submodules/TelegramUI/Components/ContextControllerImpl/Sources/ContextControllerImpl.swift",
            "submodules/TelegramUI/Components/ContextControllerImpl/Sources/PeekController.swift",
            "submodules/TelegramUI/Components/ContextControllerImpl/Sources/PinchController.swift",
        )
        for node_source in node_sources:
            with self.subTest(node_source=node_source):
                self.assertIn("accessibilityViewIsModal = true", source(node_source))

    def test_text_alert_uses_one_accessibility_link_element_and_view_traits(self) -> None:
        contents = source("submodules/Display/Source/TextAlertController.swift")
        self.assertIn("TextAlertTextAccessibilityNode", contents)
        self.assertIn("UIAccessibilityCustomAction(name: link.text, actionHandler:", contents)
        self.assertIn("self.view.traitCollection.preferredContentSizeCategory", contents)
        self.assertNotIn("TextAlertAccessibilityCustomAction", contents)

    def test_entity_text_alert_reads_traits_from_its_view(self) -> None:
        contents = source("submodules/AlertUI/Sources/TextAlertWithEntitiesController.swift")
        self.assertIn("self.view.traitCollection.preferredContentSizeCategory", contents)
        self.assertNotIn("self.traitCollection.preferredContentSizeCategory", contents)

    def test_modal_backgrounds_are_hidden_and_reduce_motion_is_respected(self) -> None:
        alert = source("submodules/Display/Source/AlertControllerNode.swift")
        action_sheet = source("submodules/Display/Source/ActionSheetControllerNode.swift")
        self.assertIn("dimContainerView.accessibilityElementsHidden = true", alert)
        for background in (
            "dismissTapView",
            "leftDimView",
            "rightDimView",
            "topDimView",
            "bottomDimView",
        ):
            self.assertIn(f"{background}.accessibilityElementsHidden = true", action_sheet)
        self.assertIn("UIAccessibility.isReduceMotionEnabled", alert)
        self.assertIn("UIAccessibility.isReduceMotionEnabled", action_sheet)

        archive = source(
            "submodules/TelegramUI/Components/Settings/ArchiveInfoScreen/Sources/ArchiveInfoScreen.swift"
        )
        self.assertIn("self.accessibilityViewIsModal = true", archive)
        self.assertIn("UIAccessibility.post(notification: .screenChanged", archive)
        self.assertIn("override public func accessibilityPerformEscape() -> Bool", archive)


class SelectionAndShareContractTests(unittest.TestCase):
    def test_share_peer_and_topic_selection_expose_full_state(self) -> None:
        peer = source("submodules/TelegramUI/Components/ShareScreen/Sources/ShareScreenItemsView.swift")
        topic = source("submodules/TelegramUI/Components/ShareScreen/Sources/ShareScreenTopicsComponent.swift")
        for contract in (
            "accessibilityLabel",
            "view.accessibilityTraits = model.selection.contains(peer.id) ? [.button, .selected] : .button",
        ):
            self.assertIn(contract, peer)
        for contract in (
            "accessibilityLabel",
            "self.accessibilityTraits = .button",
            "button.accessibilityLabel = topic.title",
        ):
            self.assertIn(contract, topic)

    def test_share_modes_focus_error_and_escape_contracts_are_retained(self) -> None:
        segmented = source("submodules/SegmentedControlNode/Sources/SegmentedControlNode.swift")
        self.assertIn("itemNode.accessibilityLabel = item.title", segmented)
        self.assertIn("itemNode.accessibilityTraits.insert(.selected)", segmented)

        node = source("submodules/TelegramUI/Components/ShareScreen/Sources/ShareScreen.swift")
        for contract in (
            "self.accessibilityViewIsModal = true",
        ):
            self.assertIn(contract, node)
        panels = source("submodules/TelegramUI/Components/ShareScreen/Sources/ShareScreenPanels.swift")
        self.assertIn("accessibilityActionIsVisible", panels)
        self.assertIn("accessibilityInputIsVisible", panels)


class GiftsContractTests(unittest.TestCase):
    def test_gift_card_exposes_semantics_activation_and_context_menu(self) -> None:
        contents = source(
            "submodules/TelegramUI/Components/Gifts/GiftItemComponent/Sources/GiftItemComponent.swift"
        )
        for contract in (
            "override public func accessibilityActivate() -> Bool",
            "self.isAccessibilityElement = exposesCard && !component.isPlaceholder",
            "self.containerButton.isAccessibilityElement = false",
            "self.accessibilityLabel = label",
            "self.accessibilityValue = values.isEmpty ? nil",
            "self.accessibilityTraits = [.image]",
            "self.accessibilityTraits.insert(.button)",
            "self.accessibilityTraits.insert(.selected)",
            "accessibilityOpenContextMenu",
        ):
            with self.subTest(contract=contract):
                self.assertIn(contract, contents)

    def test_gifts_keep_selection_limit_actions_and_stable_focus(self) -> None:
        contents = source(
            "submodules/TelegramUI/Components/PeerInfo/PeerInfoVisualMediaPaneNode/Sources/GiftsListView.swift"
        )
        for contract in (
            "accessibilityTraits.insert(.selected)",
            "accessibilityTraits.insert(.notEnabled)",
            "RequestPeer_ReachedMaximum",
            "kind: .movePrevious",
            "kind: .moveNext",
            "kind: .togglePinned",
            "accessibilityCustomActions",
            "focusedItemId",
            "UIAccessibility.post(notification: .layoutChanged, argument: accessibilityView)",
            "itemView.accessibilityElementsHidden = true",
        ):
            with self.subTest(contract=contract):
                self.assertIn(contract, contents)

    def test_collection_tabs_expose_selection_and_reorder_actions_without_duplicates(self) -> None:
        selector = source(
            "submodules/TelegramUI/Components/TabSelectorComponent/Sources/TabSelectorComponent.swift"
        )
        for contract in (
            "self.isAccessibilityElement = true",
            "self.containerNode.accessibilityElementsHidden = true",
            "self.accessibilityLabel = title",
            "self.accessibilityTraits.insert(.selected)",
            "self.accessibilityTraits.insert(.notEnabled)",
            "override func accessibilityActivate() -> Bool",
            "accessibilityReorderPreviousTitle",
            "accessibilityReorderNextTitle",
            "itemView.accessibilityCustomActions",
        ):
            with self.subTest(contract=contract):
                self.assertIn(contract, selector)
        self.assertEqual(selector.count("override func accessibilityActivate() -> Bool"), 1)

        collection_tab = source(
            "submodules/TelegramUI/Components/PeerInfo/CollectionTabItemComponent/Sources/CollectionTabItemComponent.swift"
        )
        self.assertIn("self.accessibilityLabel = component.title", collection_tab)


class AccessibilityPreferencesContractTests(unittest.TestCase):
    def test_rich_messages_scale_with_chat_text_size_and_invalidate_layout_cache(self) -> None:
        contents = source(
            "submodules/TelegramUI/Components/Chat/ChatMessageRichDataBubbleContentNode/Sources/ChatMessageRichDataBubbleContentNode.swift"
        )
        for contract in (
            "baseFontSize: CGFloat",
            "item.presentationData.fontSize.baseDisplaySize",
            "contentScale: instantPageChatMessageContentScale(baseFontSize: baseFontSize)",
            "InstantPageTextCategories.chatMessage(",
            "current.baseFontSize == baseFontSize",
        ):
            with self.subTest(contract=contract):
                self.assertIn(contract, contents)

        shared_theme = source("submodules/InstantPageUI/Sources/InstantPageChatMessageTheme.swift")
        for contract in (
            "instantPageChatMessageAuthoredFontSize: CGFloat = 17.0",
            "baseFontSize / instantPageChatMessageAuthoredFontSize",
            "static func chatMessage(primaryText: UIColor, secondaryText: UIColor)",
        ):
            with self.subTest(contract=contract):
                self.assertIn(contract, shared_theme)

    def test_settings_rows_have_voice_control_names_and_stable_targets(self) -> None:
        owners = (
            (
                "submodules/TelegramUI/Components/PeerInfo/PeerInfoScreen/Sources/ListItems/PeerInfoScreenDisclosureItem.swift",
                '"peerInfo.disclosure.',
            ),
            (
                "submodules/TelegramUI/Components/PeerInfo/PeerInfoScreen/Sources/ListItems/PeerInfoScreenActionItem.swift",
                '"peerInfo.action.',
            ),
        )
        for owner, identifier in owners:
            with self.subTest(owner=owner):
                contents = source(owner)
                self.assertIn("activateArea.accessibilityLabel = item.text", contents)
                self.assertIn("activateArea.accessibilityRespondsToUserInteraction = item.action != nil", contents)
                self.assertIn(identifier, contents)

    def test_common_modals_support_dynamic_type_and_reduce_transparency(self) -> None:
        archive = source(
            "submodules/TelegramUI/Components/Settings/ArchiveInfoScreen/Sources/ArchiveInfoScreen.swift"
        )
        archive_content = source(
            "submodules/TelegramUI/Components/Settings/ArchiveInfoScreen/Sources/ArchiveInfoContentComponent.swift"
        )
        alert_controller = source("submodules/Display/Source/AlertController.swift")
        action_sheet_controller = source("submodules/Display/Source/ActionSheetController.swift")
        alert_node = source("submodules/Display/Source/AlertControllerNode.swift")
        action_sheet_group = source("submodules/Display/Source/ActionSheetItemGroupNode.swift")

        self.assertIn("UIFontMetrics(forTextStyle: .headline)", archive)
        self.assertIn("UIFontMetrics(forTextStyle: .headline)", archive_content)
        self.assertIn("UIFontMetrics(forTextStyle: .body)", archive_content)
        self.assertIn("UIContentSizeCategory.didChangeNotification", alert_controller)
        self.assertIn("UIContentSizeCategory.didChangeNotification", action_sheet_controller)
        self.assertIn("UIAccessibility.isReduceTransparencyEnabled", alert_node)
        self.assertIn("UIAccessibility.isReduceTransparencyEnabled", action_sheet_group)

    def test_archive_info_combined_accessibility_frame_uses_screen_coordinates(self) -> None:
        contents = source(
            "submodules/TelegramUI/Components/Settings/ArchiveInfoScreen/Sources/ArchiveInfoContentComponent.swift"
        )
        self.assertIn(
            "item.title.view?.accessibilityFrame = UIAccessibility.convertToScreenCoordinates(",
            contents,
        )
        self.assertIn("), in: self.scrollView)", contents)
        self.assertNotIn("accessibilityFrameInContainerSpace", contents)

    def test_url_auth_alert_reflows_at_accessibility_sizes(self) -> None:
        contents = source("submodules/TelegramUI/Sources/ChatMessageActionUrlAuthController.swift")
        for contract in (
            "UIFontMetrics(forTextStyle: .footnote)",
            "UIFontMetrics(forTextStyle: .headline)",
            "override func contentSizeCategoryUpdated()",
            "preferredContentSizeCategory.isAccessibilityCategory",
        ):
            self.assertIn(contract, contents)


class ReleaseGateContractTests(unittest.TestCase):
    def test_share_loading_container_calls_pass_localized_strings(self) -> None:
        call_sites = (
            "submodules/TelegramCallsUI/Sources/VoiceChatJoinScreen.swift",
            "submodules/TelegramUI/Components/ShareScreen/Sources/ShareScreen.swift",
        )
        for path in call_sites:
            for line_number, line in enumerate(source(path).splitlines(), start=1):
                if "ShareLoadingContainerNode(" in line:
                    with self.subTest(path=path, line=line_number):
                        self.assertIn("strings:", line)

    def test_ui_suite_keeps_tree_audit_and_performance_budget(self) -> None:
        contents = source("Telegram/Tests/Sources/AccessibilityUITests.swift")
        intro = source("submodules/RMIntro/Sources/platform/ios/RMIntroViewController.m")
        for contract in (
            "performAccessibilityAudit()",
            "initialTreeElementBudget",
            "averageTraversalBudget",
            "maximumTraversalBudget",
            "XCTClockMetric()",
            "XCTMemoryMetric()",
            "XCTAttachment",
            "testPopulatedChatMessageContractWhenFixtureIsAvailable",
            "testChatInputHitTargetWhenFixtureIsAvailable",
            "VOICEOVER_USE_EXISTING_DATA",
            "testSettingsVoiceControlContractAndPerformanceWhenFixtureIsAvailable",
            "testChatTypingAccessibilityPerformanceWhenFixtureIsAvailable",
            "settingsTreeElementBudget",
            "typingUpdateAverageBudget",
        ):
            with self.subTest(contract=contract):
                self.assertIn(contract, contents)
        self.assertIn("CGFloat pageControlHeight = 44.0f;", intro)

    def test_workflow_runs_both_automated_gate_layers(self) -> None:
        contents = source(".github/workflows/voiceover-gate.yml")
        make = source("build-system/Make/Make.py")
        self.assertIn("runs-on: ubuntu-24.04", contents)
        self.assertNotIn("ubuntu-latest", contents)
        self.assertEqual(contents.count("actions/checkout@v5"), 2)
        self.assertNotIn("actions/checkout@v4", contents)
        self.assertIn('branches:\n      - "VoiceOver-fixes"\n      - "master"', contents)
        self.assertIn('"Telegram/**/*.swift"', contents)
        self.assertIn('"Telegram/Share/**"', contents)
        self.assertIn('"submodules/**/*.strings"', contents)
        self.assertIn("pull_request:", contents)
        self.assertIn("python3 -m unittest discover", contents)
        self.assertIn("--xcodeManagedCodesigning", contents)
        self.assertIn("--disableProvisioningProfiles", contents)
        self.assertIn("testParser.add_argument(\n        '--disableProvisioningProfiles'", make)
        self.assertIn("if self.disable_provisioning_profiles:\n            combined_arguments += ['--//Telegram:disableProvisioningProfiles']", make)
        self.assertIn("--target=Telegram:iOSAppUITestSuite", contents)
        self.assertIn("--testFilter=AccessibilityUITests", contents)
        self.assertIn("actions/upload-artifact@v7.0.2", contents)
        self.assertIn('find -H bazel-testlogs -type d -name "*.xcresult"', contents)
        self.assertIn("if-no-files-found: warn", contents)
        self.assertIn("runs-on: xcode-27", contents)
        self.assertIn('/Applications/Xcode_"${XCODE_VERSION}"*.app', contents)
        self.assertIn("Available Xcode applications:", contents)
        self.assertIn("submodules: false", contents)
        self.assertIn(
            'url."https://github.com/TelegramMessenger/tgcalls.git".insteadOf "https://github.com/Kostenkov-2021/tgcalls.git"',
            contents,
        )
        self.assertIn("git submodule update --init --recursive", contents)
        self.assertNotIn("if: github.event_name == 'workflow_dispatch'", contents)

    def test_release_process_artifacts_are_present(self) -> None:
        for artifact in (
            ".github/PULL_REQUEST_TEMPLATE.md",
            ".github/ISSUE_TEMPLATE/voiceover_tracking.md",
            "ACCESSIBILITY_CHANGELOG.md",
            "docs/VOICEOVER_RELEASE_GATE.md",
        ):
            with self.subTest(artifact=artifact):
                self.assertTrue((ROOT / artifact).is_file())


if __name__ == "__main__":
    unittest.main()
