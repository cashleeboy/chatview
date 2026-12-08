/*
 * Copyright (c) 2022 Simform Solutions
 *
 * Permission is hereby granted, free of charge, to any person obtaining a copy
 * of this software and associated documentation files (the "Software"), to deal
 * in the Software without restriction, including without limitation the rights
 * to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
 * copies of the Software, and to permit persons to whom the Software is
 * furnished to do so, subject to the following conditions:
 *
 * The above copyright notice and this permission notice shall be
 * included in all copies or substantial portions of the Software.
 *
 * THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
 * IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
 * FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
 * AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
 * LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
 * OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
 * SOFTWARE.
 */
import 'dart:io' if (kIsWeb) 'dart:html';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:scroll_to_index/scroll_to_index.dart';

import '../../chatview.dart';
import '../extensions/extensions.dart';
import 'chat_groupedlist_widget.dart';
import 'reply_popup_widget.dart';

class ChatListWidget extends StatefulWidget {
  const ChatListWidget({
    Key? key,
    required this.chatController,
    required this.assignReplyMessage,
    this.loadingWidget,
    this.loadMoreData,
    this.isLastPage,
    this.onChatListTap,
    this.textFieldConfig,
    // 🏷️ 2026-12-08 长按消息旁路回调。
    this.onMessageLongPress,
  }) : super(key: key);

  /// Provides controller for accessing few function for running chat.
  final ChatController chatController;

  /// Provides widget for loading view while pagination is enabled.
  final Widget? loadingWidget;

  /// Provides callback when user actions reaches to top and needs to load more
  /// chat
  final PaginationCallback? loadMoreData;

  /// Provides flag if there is no more next data left in list.
  final ValueGetter<bool>? isLastPage;

  /// Provides callback for assigning reply message when user swipe to chat
  /// bubble.
  final ValueSetter<Message> assignReplyMessage;

  /// Provides callback when user tap anywhere on whole chat.
  final VoidCallback? onChatListTap;

  // 🏷️ 2026-12-08 长按消息旁路回调：透传给业务层自定义菜单。
  final ChatBubbleLongPressCallback? onMessageLongPress;

  /// Provides configuration for text field config.
  final TextFieldConfiguration? textFieldConfig;

  @override
  State<ChatListWidget> createState() => ChatListWidgetState();
}

class ChatListWidgetState extends State<ChatListWidget> {
  ChatController get chatController => widget.chatController;

  List<Message> get messageList => chatController.initialMessageList;

  /// 使用 chatController.scrollController。
  /// 约定：外部（base_chat_page）必须传入 AutoScrollController 以支持「滚动到指定消息」。
  /// 防御式处理：若外部误传普通 ScrollController，这里安全降级，避免强转崩溃整个聊天列表
  /// （此时 scrollToIndex 不可用，但列表仍可正常渲染、不白屏）。
  AutoScrollController get autoScrollController {
    final sc = chatController.scrollController;
    if (sc is AutoScrollController) return sc;
    // 兜底：构造一个独立的 AutoScrollController 保证渲染不崩溃。
    // 注意该兜底控制器不与真实列表绑定，scrollToIndex 将失效；
    // 根本修复是外部始终传入 AutoScrollController。
    return _fallbackAutoScrollController ??=
        AutoScrollController(axis: Axis.vertical);
  }

  AutoScrollController? _fallbackAutoScrollController;

  FeatureActiveConfig? featureActiveConfig;
  ChatUser? currentUser;

  bool get isPaginationEnabled =>
      featureActiveConfig?.enablePagination ?? false;

  @override
  void initState() {
    super.initState();
    _initialize();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (chatViewIW != null) {
      featureActiveConfig = chatViewIW!.featureActiveConfig;
      currentUser = chatViewIW!.chatController.currentUser;
    }
  }

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<bool>(
      valueListenable: chatViewIW!.showPopUp,
      builder: (_, showPopupValue, __) => ChatGroupedListWidget(
        isLastPage: widget.isLastPage,
        loadMoreData: widget.loadMoreData,
        loadingWidget: widget.loadingWidget,
        showPopUp: showPopupValue,
        scrollController: autoScrollController,
        isEnableSwipeToSeeTime:
            featureActiveConfig?.enableSwipeToSeeTime ?? true,
        assignReplyMessage: widget.assignReplyMessage,
        onChatListTap: _onChatListTap,
        textFieldConfig: widget.textFieldConfig,
        // 🏷️ 2026-12-08 有业务层长按回调时启用长按手势。
        hasMessageLongPressCallback: widget.onMessageLongPress != null,
        onChatBubbleLongPress: (yCoordinate, xCoordinate, message) {
          if (featureActiveConfig?.enableReactionPopup ?? false) {
            chatViewIW
              ?..reactionPopupKey.currentState?.refreshWidget(
                    message: message,
                    xCoordinate: xCoordinate,
                    yCoordinate: yCoordinate,
                  )
              ..showPopUp.value = true;
          }
          if (featureActiveConfig?.enableReplySnackBar ?? false) {
            _showReplyPopup(
              message: message,
              sentByCurrentUser: message.sentBy == currentUser?.id,
            );
          }
          // 🏷️ 2026-12-08 旁路透传给业务层（微信式自定义菜单）。
          widget.onMessageLongPress?.call(yCoordinate, xCoordinate, message);
        },
      ),
    );
  }

  void _initialize() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!chatController.messageStreamController.isClosed) {
        chatController.messageStreamController.add(messageList);
      }
      if (messageList.isNotEmpty) _scrollToLastMessage();
    });
  }

  /// Scroll to last message using AutoScrollController.
  ///
  /// ListView 是 reverse: true，offset 0 即为底部（最新消息位置）。
  /// 直接 animateTo(0) 比 scrollToIndex(0) 更可靠——scroll_to_index
  /// 在目标 index 已经可见时可能跳过动画，导致初始化后消息停在顶部。
  void _scrollToLastMessage() {
    if (autoScrollController.hasClients) {
      autoScrollController.animateTo(
        0,
        duration: const Duration(milliseconds: 300),
        curve: Curves.easeOut,
      );
    }
  }

  /// Public method to scroll to a specific message index
  Future<void> scrollToIndex(int index,
      {AutoScrollPosition? preferPosition}) async {
    await autoScrollController.scrollToIndex(
      index,
      preferPosition: preferPosition ?? AutoScrollPosition.begin,
      duration: const Duration(milliseconds: 300),
    );
  }

  /// Scroll to a specific message by its ID
  Future<void> scrollToMessageById(String messageId) async {
    final index = messageList.indexWhere((message) => message.id == messageId);
    if (index != -1) {
      // Convert to list view index (list is reversed)
      final listViewIndex = messageList.length - 1 - index;
      await scrollToIndex(listViewIndex,
          preferPosition: AutoScrollPosition.middle);
    }
  }

  void _showReplyPopup({
    required Message message,
    required bool sentByCurrentUser,
  }) {
    final replyPopup = chatListConfig.replyPopupConfig;
    ScaffoldMessenger.of(context)
      ..clearSnackBars()
      ..showSnackBar(
        SnackBar(
          duration: const Duration(hours: 1),
          backgroundColor: replyPopup?.backgroundColor ?? Colors.white,
          padding: EdgeInsets.zero,
          content: replyPopup?.replyPopupBuilder?.call(
                message,
                sentByCurrentUser,
              ) ??
              ReplyPopupWidget(
                buttonTextStyle: replyPopup?.buttonTextStyle,
                topBorderColor: replyPopup?.topBorderColor,
                onMoreTap: () {
                  _onChatListTap();
                  replyPopup?.onMoreTap?.call(
                    message,
                    sentByCurrentUser,
                  );
                },
                onReportTap: () {
                  _onChatListTap();
                  replyPopup?.onReportTap?.call(
                    message,
                  );
                },
                onUnsendTap: () {
                  _onChatListTap();
                  replyPopup?.onUnsendTap?.call(
                    message,
                  );
                },
                onReplyTap: () {
                  widget.assignReplyMessage(message);
                  if (featureActiveConfig?.enableReactionPopup ?? false) {
                    chatViewIW?.showPopUp.value = false;
                  }
                  ScaffoldMessenger.of(context).hideCurrentSnackBar();
                  replyPopup?.onReplyTap?.call(message);
                },
                sentByCurrentUser: sentByCurrentUser,
              ),
        ),
      ).closed;
  }

  void _onChatListTap() {
    widget.onChatListTap?.call();
    if (!kIsWeb && (Platform.isIOS || Platform.isAndroid)) {
      FocusScope.of(context).unfocus();
    }
    chatViewIW?.showPopUp.value = false;
    ScaffoldMessenger.of(context).hideCurrentSnackBar();
  }
}
