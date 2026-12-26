import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../core/constants/app_colors.dart';
import '../../settings/providers/settings_provider.dart';
import '../../settings/screens/settings_hub_screen.dart';

/// AI chat presentation and a local conversation index.
/// The server-side AI endpoint and voice transcription are not configured yet.
class AiChatScreen extends StatefulWidget {
  const AiChatScreen({super.key});

  @override
  State<AiChatScreen> createState() => _AiChatScreenState();
}

class _AiChatScreenState extends State<AiChatScreen> {
  static const _historyKey = 'ai_chat_local_conversations_v1';

  final TextEditingController _messageController = TextEditingController();
  final ScrollController _scrollController = ScrollController();

  List<Map<String, dynamic>> _conversations = [];
  List<String> _activeMessages = [];
  String? _activeConversationId;
  bool _historyVisible = false;
  bool _isLoadingHistory = true;

  @override
  void initState() {
    super.initState();
    _loadHistory();
  }

  @override
  void dispose() {
    _messageController.dispose();
    _scrollController.dispose();
    super.dispose();
  }

  Future<void> _loadHistory() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_historyKey);
      if (raw != null && raw.isNotEmpty) {
        final decoded = jsonDecode(raw) as List<dynamic>;
        _conversations = decoded
            .whereType<Map>()
            .map((item) => Map<String, dynamic>.from(item))
            .toList()
          ..sort((a, b) => (b['updatedAt'] as int? ?? 0)
              .compareTo(a['updatedAt'] as int? ?? 0));
      }
    } catch (error) {
      debugPrint('Could not load local AI conversation history: $error');
    }
    if (mounted) setState(() => _isLoadingHistory = false);
  }

  Future<void> _persistHistory() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_historyKey, jsonEncode(_conversations));
  }

  void _startNewConversation() {
    setState(() {
      _activeConversationId = null;
      _activeMessages = [];
      _historyVisible = false;
      _messageController.clear();
    });
  }

  void _openConversation(Map<String, dynamic> conversation) {
    final messages = (conversation['messages'] as List<dynamic>? ?? [])
        .whereType<String>()
        .toList();
    setState(() {
      _activeConversationId = conversation['id'] as String?;
      _activeMessages = messages;
      _historyVisible = false;
      _messageController.clear();
    });
    _scrollToLatest();
  }

  Future<void> _sendMessage() async {
    final message = _messageController.text.trim();
    if (message.isEmpty) return;

    final now = DateTime.now().millisecondsSinceEpoch;
    final id = _activeConversationId ?? now.toString();
    final index = _conversations.indexWhere((item) => item['id'] == id);

    setState(() {
      _activeConversationId = id;
      _activeMessages = [..._activeMessages, message];
      if (index >= 0) {
        final existing = Map<String, dynamic>.from(_conversations[index]);
        existing['messages'] = List<String>.from(_activeMessages);
        existing['updatedAt'] = now;
        _conversations[index] = existing;
      } else {
        _conversations.insert(0, {
          'id': id,
          'title': message.length > 48 ? '${message.substring(0, 48)}…' : message,
          'updatedAt': now,
          'messages': List<String>.from(_activeMessages),
        });
      }
      _conversations.sort((a, b) =>
          (b['updatedAt'] as int).compareTo(a['updatedAt'] as int));
      _messageController.clear();
    });

    try {
      await _persistHistory();
    } catch (error) {
      debugPrint('Could not save local AI conversation: $error');
    }
    _scrollToLatest();
  }

  void _scrollToLatest() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_scrollController.hasClients) {
        _scrollController.animateTo(
          _scrollController.position.maxScrollExtent,
          duration: const Duration(milliseconds: 220),
          curve: Curves.easeOut,
        );
      }
    });
  }

  void _openSettings() {
    setState(() => _historyVisible = false);
    Navigator.of(context).push<void>(
      MaterialPageRoute<void>(
        settings: const RouteSettings(name: '/settings_hub'),
        builder: (_) => const SettingsHubScreen(),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final settings = context.watch<SettingsProvider>();
    final palette = settings.currentPalette;
    final isArabic = settings.languageCode == 'ar';

    return Scaffold(
      backgroundColor: Colors.transparent,
      resizeToAvoidBottomInset: true,
      body: SafeArea(
        top: false,
        child: LayoutBuilder(
          builder: (context, constraints) {
            return Stack(
              children: [
                Column(
                  children: [
                    Expanded(
                      child: _activeMessages.isEmpty
                          ? _buildWelcome(settings, isArabic)
                          : _buildMessages(isArabic),
                    ),
                    _buildComposer(settings, palette, isArabic),
                  ],
                ),
                PositionedDirectional(
                  top: 7,
                  end: 12,
                  child: Material(
                    color: Colors.white,
                    shape: const CircleBorder(),
                    elevation: 2,
                    child: InkWell(
                      key: const ValueKey('ai-conversation-history-toggle'),
                      customBorder: const CircleBorder(),
                      onTap: () => setState(
                        () => _historyVisible = !_historyVisible,
                      ),
                      child: SizedBox(
                        width: 42,
                        height: 42,
                        child: Center(
                          child: SvgPicture.asset(
                            'assets/icons/notes_actions_menu.svg',
                            width: 23,
                            height: 23,
                            colorFilter: const ColorFilter.mode(
                              AppColors.textPrimary,
                              BlendMode.srcIn,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
                if (_historyVisible)
                  PositionedDirectional(
                    top: 56,
                    start: 12,
                    end: 12,
                    child: _buildHistoryPanel(
                      settings,
                      palette,
                      isArabic,
                      constraints.maxHeight,
                    ),
                  ),
              ],
            );
          },
        ),
      ),
    );
  }

  Widget _buildWelcome(SettingsProvider settings, bool isArabic) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(28, 54, 28, 20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            SvgPicture.asset(
              'assets/icons/observant.svg',
              width: 34,
              height: 34,
              colorFilter: ColorFilter.mode(
                settings.appBackgroundTextColor,
                BlendMode.srcIn,
              ),
            ),
            const SizedBox(height: 10),
            Text(
              isArabic ? 'مرحباً، كيف أساعدك اليوم؟' : 'Good Morning',
              textAlign: TextAlign.center,
              style: TextStyle(
                color: settings.appBackgroundTextColor,
                fontSize: 16,
                fontWeight: FontWeight.w500,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildMessages(bool isArabic) {
    return ListView.separated(
      controller: _scrollController,
      padding: const EdgeInsetsDirectional.fromSTEB(16, 62, 16, 18),
      itemCount: _activeMessages.length,
      separatorBuilder: (_, __) => const SizedBox(height: 12),
      itemBuilder: (context, index) {
        return Align(
          alignment: AlignmentDirectional.centerEnd,
          child: Container(
            constraints: const BoxConstraints(maxWidth: 310),
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: AppColors.borderLight),
            ),
            child: Text(
              _activeMessages[index],
              style: const TextStyle(
                color: AppColors.textPrimary,
                fontSize: 14,
                height: 1.45,
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _buildComposer(
    SettingsProvider settings,
    AppPalette palette,
    bool isArabic,
  ) {
    return Padding(
      padding: const EdgeInsetsDirectional.fromSTEB(14, 8, 14, 12),
      child: Container(
        padding: const EdgeInsets.fromLTRB(14, 11, 10, 9),
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(19),
          border: Border.all(color: AppColors.borderLight.withValues(alpha: .8)),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: .035),
              blurRadius: 12,
              offset: const Offset(0, 3),
            ),
          ],
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              key: const ValueKey('ai-message-input'),
              controller: _messageController,
              minLines: 1,
              maxLines: 4,
              keyboardType: TextInputType.multiline,
              textInputAction: TextInputAction.newline,
              textDirection: Directionality.of(context),
              onChanged: (_) => setState(() {}),
              style: const TextStyle(
                color: AppColors.textPrimary,
                fontSize: 14,
              ),
              decoration: InputDecoration(
                hintText: isArabic ? 'كيف يمكنني مساعدتك اليوم؟' : 'How can I help you today?',
                hintStyle: const TextStyle(
                  color: AppColors.textMuted,
                  fontSize: 13,
                ),
                isDense: true,
                border: InputBorder.none,
                contentPadding: EdgeInsets.zero,
              ),
            ),
            const SizedBox(height: 8),
            Row(
              children: [
                Tooltip(
                  message: isArabic ? 'إضافة مرفق' : 'Add attachment',
                  child: InkWell(
                    key: const ValueKey('ai-attachment-button'),
                    customBorder: const CircleBorder(),
                    onTap: () => ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(
                        content: Text(
                          isArabic
                              ? 'إرفاق الملفات والصور غير متاح بعد'
                              : 'Attachments are not available yet',
                        ),
                      ),
                    ),
                    child: const SizedBox(
                      width: 30,
                      height: 30,
                      child: Icon(
                        Icons.add_rounded,
                        size: 20,
                        color: AppColors.textPrimary,
                      ),
                    ),
                  ),
                ),
                const Spacer(),
                Tooltip(
                  message: _messageController.text.trim().isNotEmpty
                      ? (isArabic ? 'إرسال' : 'Send')
                      : (isArabic ? 'الإدخال الصوتي غير مهيأ' : 'Voice input is not configured'),
                  child: Material(
                    color: AppColors.textPrimary,
                    shape: const CircleBorder(),
                    child: InkWell(
                      key: const ValueKey('ai-send-or-voice-button'),
                      customBorder: const CircleBorder(),
                      onTap: _messageController.text.trim().isNotEmpty
                          ? _sendMessage
                          : () => ScaffoldMessenger.of(context).showSnackBar(
                                SnackBar(
                                  content: Text(
                                    isArabic
                                        ? 'الإدخال الصوتي غير مهيأ بعد'
                                        : 'Voice input is not configured yet',
                                  ),
                                ),
                              ),
                      child: SizedBox(
                        width: 34,
                        height: 34,
                        child: Icon(
                          _messageController.text.trim().isNotEmpty
                              ? Icons.arrow_upward_rounded
                              : Icons.mic_none_rounded,
                          color: Colors.white,
                          size: 18,
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildHistoryPanel(
    SettingsProvider settings,
    AppPalette palette,
    bool isArabic,
    double availableHeight,
  ) {
    final panelHeight = (availableHeight * .52).clamp(260.0, 410.0);
    return Material(
      color: Colors.white,
      elevation: 10,
      shadowColor: Colors.black.withValues(alpha: .14),
      borderRadius: BorderRadius.circular(20),
      clipBehavior: Clip.antiAlias,
      child: SizedBox(
        height: panelHeight,
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsetsDirectional.fromSTEB(10, 8, 12, 8),
              child: Row(
                children: [
                  IconButton(
                    key: const ValueKey('ai-new-conversation-button'),
                    tooltip: isArabic ? 'محادثة جديدة' : 'New conversation',
                    onPressed: _startNewConversation,
                    icon: Icon(Icons.add_rounded, color: palette.primary),
                  ),
                  Expanded(
                    child: Text(
                      isArabic ? 'المحادثات السابقة' : 'Previous conversations',
                      textAlign: TextAlign.center,
                      style: const TextStyle(
                        color: AppColors.textPrimary,
                        fontSize: 14,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  IconButton(
                    tooltip: isArabic ? 'إغلاق' : 'Close',
                    onPressed: () => setState(() => _historyVisible = false),
                    icon: const Icon(Icons.close_rounded, size: 20),
                  ),
                ],
              ),
            ),
            const Divider(height: 1, color: AppColors.borderLight),
            Expanded(
              child: _isLoadingHistory
                  ? Center(child: CircularProgressIndicator(color: palette.primary))
                  : _conversations.isEmpty
                      ? Center(
                          child: Text(
                            isArabic ? 'لا توجد محادثات سابقة' : 'No previous conversations',
                            style: const TextStyle(
                              color: AppColors.textSecondary,
                              fontSize: 13,
                            ),
                          ),
                        )
                      : ListView.separated(
                          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                          itemCount: _conversations.length,
                          separatorBuilder: (_, __) => const Divider(
                            height: 1,
                            color: AppColors.borderLight,
                          ),
                          itemBuilder: (context, index) {
                            final item = _conversations[index];
                            final selected = item['id'] == _activeConversationId;
                            return ListTile(
                              dense: true,
                              selected: selected,
                              selectedTileColor: palette.primary.withValues(alpha: .07),
                              leading: Icon(
                                Icons.chat_bubble_outline_rounded,
                                size: 19,
                                color: selected ? palette.primary : AppColors.textSecondary,
                              ),
                              title: Text(
                                item['title'] as String? ?? (isArabic ? 'محادثة جديدة' : 'New conversation'),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  color: AppColors.textPrimary,
                                  fontSize: 13,
                                ),
                              ),
                              onTap: () => _openConversation(item),
                            );
                          },
                        ),
            ),
            Align(
              alignment: AlignmentDirectional.bottomEnd,
              child: Padding(
                padding: const EdgeInsetsDirectional.fromSTEB(8, 4, 12, 8),
                child: IconButton(
                  key: const ValueKey('ai-history-settings-button'),
                  tooltip: isArabic ? 'الإعدادات' : 'Settings',
                  onPressed: _openSettings,
                  icon: SvgPicture.asset(
                    'assets/icons/settings_adjustments.svg',
                    width: 23,
                    height: 23,
                    colorFilter: const ColorFilter.mode(
                      AppColors.textPrimary,
                      BlendMode.srcIn,
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
