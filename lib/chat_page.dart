import 'dart:io';
import 'dart:async';
import 'package:flutter/material.dart';

import 'package:image_picker/image_picker.dart';
import 'package:uuid/uuid.dart';
import 'database_helper.dart';
import 'services/cloud_sync_service.dart';
import 'calling_page.dart';
import 'services/call_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:provider/provider.dart';
import 'package:intl/intl.dart';
import 'package:file_picker/file_picker.dart';
import 'package:open_filex/open_filex.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:flutter_linkify/flutter_linkify.dart';
import 'package:url_launcher/url_launcher.dart';

class ChatPage extends StatefulWidget {
  final int partyId;
  final String partyName;

  const ChatPage({super.key, required this.partyId, required this.partyName});

  @override
  State<ChatPage> createState() => _ChatPageState();
}

class _ChatPageState extends State<ChatPage> {
  final TextEditingController _msgController = TextEditingController();
  final ScrollController _scrollController = ScrollController();
  final ImagePicker _picker = ImagePicker();
  bool _isUploading = false;
  bool _isAdmin = true;
  String? _partyServerId;
  StreamSubscription? _msgSubscription;
  Map<String, dynamic>? _replyingTo;
  String? _highlightedMessageId;
  final Map<String, GlobalKey> _messageKeys = {};
  List<Map<String, dynamic>> _messages = [];
  double? _previousScrollPosition;
  bool _showReturnButton = false;
  bool _isAutoScrolling = false;

  @override
  void initState() {
    super.initState();
    _checkUserRole();
    _fetchServerId();

    _scrollController.addListener(_onScroll);
    // Listen for incoming messages to mark as read while chat is active
    _msgSubscription = DatabaseHelper.instance.transactionsStream.listen((_) {
      if (mounted && _partyServerId != null) {
        CloudSyncService.markMessagesAsRead(
          _partyServerId!,
          widget.partyId,
          _isAdmin,
        );
      }
    });
  }

  void _onScroll() {
    if (_isAutoScrolling) return;

    if (_scrollController.offset > 50) {
      if (!_showReturnButton && mounted) {
        setState(() {
          _showReturnButton = true;
        });
      }
    } else {
      if (_showReturnButton && mounted) {
        setState(() {
          _showReturnButton = false;
          _previousScrollPosition = null; // Clear if hit bottom manually
        });
      }
    }
  }

  @override
  void dispose() {
    _msgSubscription?.cancel();
    _msgController.dispose();
    _scrollController.dispose();
    super.dispose();
  }

  Future<void> _fetchServerId() async {
    final partyMap = (await DatabaseHelper.instance.getParties()).firstWhere(
      (p) => p['id'] == widget.partyId,
      orElse: () => {},
    );
    if (partyMap.isNotEmpty && mounted) {
      setState(() {
        _partyServerId = partyMap['server_id'];
      });
      // Mark as read when opening chat
      if (_partyServerId != null) {
        CloudSyncService.markMessagesAsRead(
          _partyServerId!,
          widget.partyId,
          _isAdmin,
        );
      }
    }
  }

  Future<void> _checkUserRole() async {
    final prefs = await SharedPreferences.getInstance();
    final isAdmin = prefs.getBool('is_admin_logged_in') ?? false;
    if (mounted) setState(() => _isAdmin = isAdmin);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFFF8F9FE), // App Background
      appBar: AppBar(
        backgroundColor: const Color(0xFF0A192F), // App Deep Blue
        elevation: 1,
        title: Row(
          children: [
            CircleAvatar(
              backgroundColor: Colors.white24,
              child: Text(
                (_isAdmin ? widget.partyName[0] : 'A').toUpperCase(),
                style: const TextStyle(color: Colors.white),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    _isAdmin ? widget.partyName : 'ADMIN',
                    style: const TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  const Text(
                    'Online',
                    style: TextStyle(fontSize: 12, color: Colors.white70),
                  ),
                ],
              ),
            ),
          ],
        ),
        actions: [
          IconButton(
            icon: const Icon(Icons.call, color: Colors.white),
            onPressed: () {
              if (_isAdmin && _partyServerId == null) {
                ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(content: Text('Wait for sync to call...')),
                );
                return;
              }

              final callProvider = Provider.of<CallProvider>(
                context,
                listen: false,
              );
              Navigator.push(
                context,
                MaterialPageRoute(
                  builder: (context) => CallingPage(
                    otherUserName: _isAdmin ? widget.partyName : 'ADMIN',
                    otherUserId: _isAdmin ? _partyServerId! : 'ADMIN',
                    signaling: callProvider.signaling,
                    isIncoming: false,
                  ),
                ),
              );
            },
          ),
          IconButton(
            icon: const Icon(Icons.more_vert, color: Colors.white),
            onPressed: () {},
          ),
        ],
      ),
      body: Stack(
        children: [
          Container(
            child: SafeArea(
              child: Column(
                children: [
                  Expanded(child: _buildMessageList()),
                  if (_isUploading)
                    const LinearProgressIndicator(color: Color(0xFF1A237E)),
                  _buildInputArea(),
                ],
              ),
            ),
          ),
          if (_showReturnButton)
            Positioned(
              bottom: 80,
              right: 16,
              child: FloatingActionButton(
                mini: true,
                backgroundColor: const Color(0xFF1A237E),
                onPressed: _returnToReplyMessage,
                elevation: 4,
                child: const Icon(
                  Icons.keyboard_double_arrow_down,
                  color: Colors.white,
                ),
              ),
            ),
        ],
      ),
    );
  }

  void _showComingSoon(String feature) {
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text('$feature coming soon!')));
  }

  Widget _buildMessageList() {
    return StreamBuilder<List<Map<String, dynamic>>>(
      stream: DatabaseHelper.instance.getMessagesStream(widget.partyId),
      builder: (context, snapshot) {
        if (!snapshot.hasData) {
          return const Center(child: CircularProgressIndicator());
        }
        final messages = snapshot.data!;
        _messages = messages; // Store for scrolling

        // Populate message keys for scrolling
        for (var m in messages) {
          if (m['server_id'] != null &&
              !_messageKeys.containsKey(m['server_id'])) {
            _messageKeys[m['server_id']!] = GlobalKey();
          }
        }

        return ListView.builder(
          controller: _scrollController,
          reverse: true,
          cacheExtent:
              5000, // Provides a wider rendering window to catch fast programmatic jump estimations
          padding: const EdgeInsets.symmetric(vertical: 10),
          itemCount: messages.length,
          itemBuilder: (context, index) {
            final msg = messages[index];
            final isMe = _isAdmin
                ? (msg['sender_type'] == 'admin')
                : (msg['sender_type'] == 'party');
            final isDeleted = (msg['is_deleted'] ?? 0) == 1;

            return Dismissible(
              key: Key(msg['id'].toString()),
              direction: DismissDirection.startToEnd,
              confirmDismiss: (_) async {
                _onReply(msg);
                return false;
              },
              background: Container(
                alignment: Alignment.centerLeft,
                padding: const EdgeInsets.only(left: 20),
                child: const Icon(Icons.reply, color: Colors.grey),
              ),
              child: GestureDetector(
                onLongPress: () => _showMessageOptions(msg, isMe),
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 600),
                  curve: Curves.easeInOut,
                  color: _highlightedMessageId == msg['server_id']
                      ? Colors.blue.withValues(alpha: 0.25)
                      : Colors.transparent,
                  width: double.infinity,
                  padding: const EdgeInsets.symmetric(vertical: 2),
                  child: Align(
                    key:
                        _messageKeys[msg['server_id']], // Add key for scrolling
                    alignment: isMe
                        ? Alignment.centerRight
                        : Alignment.centerLeft,
                    child: Container(
                      constraints: BoxConstraints(
                        maxWidth: MediaQuery.of(context).size.width * 0.75,
                      ),
                      margin: const EdgeInsets.symmetric(horizontal: 12),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 8,
                      ),
                      decoration: BoxDecoration(
                        color: isMe ? const Color(0xFFE8EAF6) : Colors.white,
                        borderRadius: BorderRadius.only(
                          topLeft: const Radius.circular(12),
                          topRight: const Radius.circular(12),
                          bottomLeft: Radius.circular(isMe ? 12 : 0),
                          bottomRight: Radius.circular(isMe ? 0 : 12),
                        ),
                        boxShadow: [
                          BoxShadow(
                            color: Colors.black.withValues(alpha: 0.05),
                            blurRadius: 2,
                            offset: const Offset(0, 1),
                          ),
                        ],
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.end,
                        children: [
                          // Reply Preview in bubble
                          if (msg['reply_to_serverId'] != null && !isDeleted)
                            GestureDetector(
                              onTap: () =>
                                  _scrollToMessage(msg['reply_to_serverId']),
                              child: Container(
                                padding: const EdgeInsets.all(8),
                                margin: const EdgeInsets.only(bottom: 6),
                                decoration: BoxDecoration(
                                  color: Colors.black.withValues(alpha: 0.05),
                                  borderRadius: BorderRadius.circular(8),
                                  border: const Border(
                                    left: BorderSide(
                                      color: Color(0xFF1A237E),
                                      width: 4,
                                    ),
                                  ),
                                ),
                                child: Text(
                                  msg['reply_to_message'] ?? 'Message',
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    fontSize: 12,
                                    color: Colors.black54,
                                  ),
                                ),
                              ),
                            ),

                          if (!isDeleted) ...[
                            if (msg['message_type'] == 'image')
                              ClipRRect(
                                borderRadius: BorderRadius.circular(8),
                                child: _buildImage(
                                  msg['local_file_path'] ??
                                      msg['cloud_file_url'],
                                  msg['file_name'],
                                ),
                              )
                            else if (msg['message_type'] == 'file')
                              _buildFileLink(
                                msg['file_name'] ?? 'Document',
                                msg['local_file_path'] ?? msg['cloud_file_url'],
                              ),

                            if (msg['message'] != null &&
                                msg['message'].isNotEmpty)
                              Padding(
                                padding: const EdgeInsets.only(top: 4),
                                child: SelectableLinkify(
                                  text: msg['message'],
                                  onOpen: (link) async {
                                    final Uri uri = Uri.parse(link.url);
                                    if (await canLaunchUrl(uri)) {
                                      await launchUrl(uri);
                                    } else {
                                      if (mounted) {
                                        ScaffoldMessenger.of(
                                          context,
                                        ).showSnackBar(
                                          SnackBar(
                                            content: Text(
                                              'Could not open ${link.url}',
                                            ),
                                          ),
                                        );
                                      }
                                    }
                                  },
                                  options: const LinkifyOptions(
                                    humanize: false,
                                  ),
                                  style: const TextStyle(
                                    fontSize: 15,
                                    color: Colors.black87,
                                  ),
                                  linkStyle: const TextStyle(
                                    fontSize: 15,
                                    color: Colors.blue,
                                    decoration: TextDecoration.underline,
                                  ),
                                ),
                              ),
                          ] else
                            Padding(
                              padding: const EdgeInsets.symmetric(vertical: 4),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  const Icon(
                                    Icons.block,
                                    size: 14,
                                    color: Colors.grey,
                                  ),
                                  const SizedBox(width: 4),
                                  Text(
                                    isMe
                                        ? 'You deleted this message'
                                        : 'This message was deleted',
                                    style: const TextStyle(
                                      fontSize: 14,
                                      fontStyle: FontStyle.italic,
                                      color: Colors.black54,
                                    ),
                                  ),
                                ],
                              ),
                            ),

                          const SizedBox(height: 2),
                          Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(
                                _formatTime(msg['timestamp']),
                                style: TextStyle(
                                  fontSize: 10,
                                  color: Colors.grey[600],
                                ),
                              ),
                              if (isMe && !isDeleted) ...[
                                const SizedBox(width: 4),
                                Builder(
                                  builder: (context) {
                                    IconData icon;
                                    Color color = Colors.grey[600]!;
                                    final int status = msg['status'] ?? 0;
                                    if (status == 0) {
                                      icon = Icons.access_time;
                                    } else if (status == 1)
                                      icon = Icons.check;
                                    else {
                                      icon = Icons.done_all;
                                      if (status >= 3) color = Colors.blue;
                                    }
                                    return Icon(icon, size: 14, color: color);
                                  },
                                ),
                              ],
                            ],
                          ),
                          if (isMe && !isDeleted) _buildStatusInfoText(msg),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            );
          },
        );
      },
    );
  }

  Widget _buildStatusInfoText(Map<String, dynamic> msg) {
    final status = msg['status'] ?? 0;
    String deliveredPart = '';
    String readPart = '';

    try {
      if (msg['delivered_at'] != null) {
        final dt = DateTime.parse(msg['delivered_at']);
        deliveredPart = "D: ${DateFormat('hh:mm a').format(dt)}";
      }

      if (status >= 3 && msg['read_at'] != null) {
        final dt = DateTime.parse(msg['read_at']);
        readPart = "R: ${DateFormat('hh:mm a').format(dt)}";
      }
    } catch (_) {}

    if (deliveredPart.isEmpty && readPart.isEmpty) {
      return const SizedBox.shrink();
    }

    return Padding(
      padding: const EdgeInsets.only(top: 2),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (deliveredPart.isNotEmpty)
            Text(
              deliveredPart,
              style: TextStyle(
                fontSize: 8,
                color: Colors.grey[600],
                fontStyle: FontStyle.italic,
              ),
            ),
          if (deliveredPart.isNotEmpty && readPart.isNotEmpty)
            const SizedBox(width: 6),
          if (readPart.isNotEmpty)
            Text(
              readPart,
              style: TextStyle(
                fontSize: 8,
                color: Colors.blue[700],
                fontStyle: FontStyle.italic,
                fontWeight: FontWeight.bold,
              ),
            ),
        ],
      ),
    );
  }

  void _showMessageOptions(Map<String, dynamic> msg, bool isMe) {
    final bool isDeleted = (msg['is_deleted'] ?? 0) == 1;

    final bool canEdit =
        !isDeleted &&
        isMe &&
        msg['message_type'] == 'text' &&
        DateTime.now().difference(DateTime.parse(msg['timestamp'])).inMinutes <
            5;

    showModalBottomSheet(
      context: context,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (context) {
        return SafeArea(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (!isDeleted)
                ListTile(
                  leading: const Icon(Icons.reply_outlined, color: Colors.grey),
                  title: const Text('Reply'),
                  onTap: () {
                    Navigator.pop(context);
                    _onReply(msg);
                  },
                ),
              if (canEdit)
                ListTile(
                  leading: const Icon(Icons.edit_outlined, color: Colors.blue),
                  title: const Text('Edit'),
                  onTap: () {
                    Navigator.pop(context);
                    _showEditDialog(msg);
                  },
                ),
              ListTile(
                leading: const Icon(Icons.delete_outline, color: Colors.orange),
                title: const Text('Delete for me'),
                onTap: () async {
                  Navigator.pop(context);
                  await DatabaseHelper.instance.deleteMessage(msg['id']);
                },
              ),
              if (!isDeleted && isMe && msg['server_id'] != null)
                ListTile(
                  leading: const Icon(Icons.delete_forever, color: Colors.red),
                  title: const Text('Delete for everyone'),
                  onTap: () async {
                    Navigator.pop(context);
                    // 1. Mark as Deleted in Cloud
                    await CloudSyncService.deleteMessageForEveryone(
                      _partyServerId!,
                      msg['server_id'],
                    );
                    // 2. Mark as Deleted Locally (instead of removing)
                    await DatabaseHelper.instance.markMessageDeleted(
                      msg['server_id'],
                    );
                  },
                ),
              ListTile(
                leading: const Icon(Icons.close),
                title: const Text('Cancel'),
                onTap: () => Navigator.pop(context),
              ),
              const SizedBox(height: 10),
            ],
          ),
        );
      },
    );
  }

  void _showEditDialog(Map<String, dynamic> msg) {
    final TextEditingController editController = TextEditingController(
      text: msg['message'],
    );
    showDialog(
      context: context,
      builder: (context) {
        return AlertDialog(
          title: const Text('Edit Message'),
          content: TextField(
            controller: editController,
            autofocus: true,
            decoration: const InputDecoration(hintText: 'Type message...'),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Cancel'),
            ),
            ElevatedButton(
              onPressed: () async {
                final newText = editController.text.trim();
                if (newText.isNotEmpty && newText != msg['message']) {
                  // 1. Update Locally
                  await DatabaseHelper.instance.editMessage(msg['id'], newText);
                  // 2. Update in Cloud
                  if (msg['server_id'] != null) {
                    await CloudSyncService.editMessageInCloud(
                      _partyServerId!,
                      msg['server_id'],
                      newText,
                    );
                  }
                }
                if (mounted) Navigator.pop(context);
              },
              child: const Text('Save'),
            ),
          ],
        );
      },
    );
  }

  String _formatTime(String? timestamp) {
    if (timestamp == null) return '';
    try {
      final dt = DateTime.parse(timestamp);
      return DateFormat('hh:mm a').format(dt);
    } catch (_) {
      return '';
    }
  }

  void _showAttachmentModal() {
    showModalBottomSheet(
      backgroundColor: Colors.transparent,
      context: context,
      builder: (builder) => SizedBox(
        height: 278,
        width: MediaQuery.of(context).size.width,
        child: Card(
          margin: const EdgeInsets.all(18),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(15),
          ),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 20),
            child: Column(
              children: [
                Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    _attachmentIcon(
                      Icons.insert_drive_file,
                      Colors.indigo,
                      'Document',
                      _pickGeneralFile,
                    ),
                    const SizedBox(width: 40),
                    _attachmentIcon(
                      Icons.camera_alt,
                      Colors.pink,
                      'Camera',
                      () {
                        Navigator.pop(context);
                        _pickImage(ImageSource.camera);
                      },
                    ),
                    const SizedBox(width: 40),
                    _attachmentIcon(
                      Icons.insert_photo,
                      Colors.purple,
                      'Gallery',
                      () {
                        Navigator.pop(context);
                        _pickImage(ImageSource.gallery);
                      },
                    ),
                  ],
                ),
                const SizedBox(height: 30),
                Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    _attachmentIcon(
                      Icons.headset,
                      Colors.orange,
                      'Audio',
                      () => _showComingSoon('Audio'),
                    ),
                    const SizedBox(width: 40),
                    _attachmentIcon(
                      Icons.picture_as_pdf,
                      Colors.redAccent,
                      'Ledger PDF',
                      () => _showComingSoon('Ledger PDF Sharing'),
                    ),
                    const SizedBox(width: 40),
                    _attachmentIcon(
                      Icons.receipt_long,
                      Colors.blue,
                      'Bill/Invoice',
                      () => _showComingSoon('Bill Sharing'),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _attachmentIcon(
    IconData icon,
    Color color,
    String text,
    VoidCallback onTap,
  ) {
    return InkWell(
      onTap: () {
        if (text == 'Document') Navigator.pop(context);
        onTap();
      },
      child: Column(
        children: [
          CircleAvatar(
            radius: 30,
            backgroundColor: color,
            child: Icon(icon, size: 29, color: Colors.white),
          ),
          const SizedBox(height: 5),
          Text(text, style: const TextStyle(fontSize: 12)),
        ],
      ),
    );
  }

  Widget _buildInputArea() {
    return Container(
      padding: const EdgeInsets.all(8),
      child: Column(
        children: [
          if (_replyingTo != null) _buildReplyPreview(),
          Row(
            children: [
              Expanded(
                child: Container(
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(25),
                  ),
                  child: Row(
                    children: [
                      IconButton(
                        icon: const Icon(
                          Icons.emoji_emotions_outlined,
                          color: Colors.grey,
                        ),
                        onPressed: () {},
                      ),
                      Expanded(
                        child: TextField(
                          controller: _msgController,
                          minLines: 1,
                          maxLines: 5,
                          onChanged: (val) => setState(() {}),
                          decoration: const InputDecoration(
                            hintText: 'Message',
                            border: InputBorder.none,
                            contentPadding: EdgeInsets.symmetric(
                              horizontal: 10,
                              vertical: 12,
                            ),
                          ),
                        ),
                      ),
                      IconButton(
                        icon: const Icon(Icons.attach_file, color: Colors.grey),
                        onPressed: _showAttachmentModal,
                      ),
                      if (_msgController.text.isEmpty)
                        IconButton(
                          icon: const Icon(
                            Icons.camera_alt,
                            color: Colors.grey,
                          ),
                          onPressed: () => _pickImage(ImageSource.camera),
                        ),
                    ],
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Container(
                decoration: const BoxDecoration(
                  color: Color(0xFF1A237E),
                  shape: BoxShape.circle,
                ),
                child: IconButton(
                  icon: Icon(
                    _msgController.text.trim().isEmpty ? Icons.mic : Icons.send,
                    color: Colors.white,
                  ),
                  onPressed: _msgController.text.trim().isEmpty
                      ? () => _showComingSoon('Voice message')
                      : _sendTextMessage,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildReplyPreview() {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      margin: const EdgeInsets.only(bottom: 8),
      decoration: const BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.vertical(top: Radius.circular(15)),
      ),
      child: Row(
        children: [
          Container(width: 4, height: 40, color: const Color(0xFF1A237E)),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  _replyingTo!['sender_type'] == 'admin'
                      ? 'You'
                      : widget.partyName,
                  style: const TextStyle(
                    fontWeight: FontWeight.bold,
                    color: Color(0xFF1A237E),
                    fontSize: 13,
                  ),
                ),
                Text(
                  _replyingTo!['message'] ?? 'Media',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(color: Colors.black54, fontSize: 12),
                ),
              ],
            ),
          ),
          IconButton(
            icon: const Icon(Icons.close, size: 20, color: Colors.grey),
            onPressed: () => setState(() => _replyingTo = null),
          ),
        ],
      ),
    );
  }

  void _onReply(Map<String, dynamic> msg) {
    if ((msg['is_deleted'] ?? 0) == 1) return;
    setState(() => _replyingTo = msg);
  }

  void _scrollToMessage(String? serverId) {
    if (serverId == null) return;

    // Find index of the reply message
    final int idx = _messages.indexWhere((m) => m['server_id'] == serverId);
    if (idx == -1) {
      debugPrint('Original message not found in local memory: $serverId');
      return;
    }

    _previousScrollPosition ??= _scrollController.offset;
    _isAutoScrolling =
        true; // Block scroll listener from hiding the button early
    setState(() {
      _showReturnButton = true;
    });

    final key = _messageKeys[serverId];

    if (key != null && key.currentContext != null) {
      // If visible or rendered, simple scroll
      Scrollable.ensureVisible(
        key.currentContext!,
        alignment: 0.5,
        duration: const Duration(milliseconds: 500),
        curve: Curves.easeInOut,
      ).then((_) => _isAutoScrolling = false);
    } else {
      // If not rendered (too far up/down), instantaneous jump to estimate
      // Reverse: true means index 0 is at bottom (offset 0). 110px average message height + spacing
      double targetOffset = idx * 110.0;

      if (_scrollController.hasClients) {
        final double maxScroll = _scrollController.position.maxScrollExtent;
        if (targetOffset > maxScroll) targetOffset = maxScroll;
        _scrollController.jumpTo(targetOffset);
      }

      // Give Flutter a few milliseconds to inflate the widgets across the 5000px cache boundary
      Future.delayed(const Duration(milliseconds: 80), () {
        final keyDelayed = _messageKeys[serverId];
        if (keyDelayed != null && keyDelayed.currentContext != null) {
          Scrollable.ensureVisible(
            keyDelayed.currentContext!,
            alignment: 0.5,
            duration: const Duration(milliseconds: 300),
            curve: Curves.easeInOut,
          ).then((_) => _isAutoScrolling = false);
        } else {
          _isAutoScrolling = false;
        }
      });
    }

    // Highlight message
    setState(() => _highlightedMessageId = serverId);
    Future.delayed(const Duration(seconds: 2), () {
      if (mounted) setState(() => _highlightedMessageId = null);
    });
  }

  void _returnToReplyMessage() {
    _isAutoScrolling = true;
    final double target = _previousScrollPosition ?? 0.0;

    _scrollController
        .animateTo(
          target,
          duration: const Duration(milliseconds: 300),
          curve: Curves.easeInOut,
        )
        .then((_) {
          _isAutoScrolling = false;
          if (mounted) {
            if (target <= 20) {
              setState(() {
                _showReturnButton = false;
                _previousScrollPosition = null;
              });
            } else {
              setState(() {
                _previousScrollPosition = null;
              });
            }
          }
        });
  }

  Future<void> _sendTextMessage() async {
    final text = _msgController.text.trim();
    if (text.isEmpty) return;

    try {
      debugPrint('🚀 Sending message: $text');
      _msgController.clear();

      final replyToId = _replyingTo?['server_id'];
      final replyToMsg = _replyingTo?['message'];
      setState(() => _replyingTo = null);

      await DatabaseHelper.instance.insertDownloadedMessage(
        partyId: widget.partyId,
        senderType: _isAdmin ? 'admin' : 'party',
        message: text,
        messageType: 'text',
        timestamp: DateTime.now().toIso8601String(),
        serverId: const Uuid().v4(),
        status: 0,
        replyToId: replyToId,
        replyToMsg: replyToMsg,
      );
      debugPrint('✅ Message inserted locally');

      if (mounted) setState(() {}); // 👈 Reset Send/Mic icon immediately

      CloudSyncService.uploadUnsynced();

      if (_scrollController.hasClients) {
        _scrollController.animateTo(
          0,
          duration: const Duration(milliseconds: 300),
          curve: Curves.easeOut,
        );
      }
    } catch (e) {
      debugPrint('❌ Error sending message: $e');
    }
  }

  Future<void> _pickImage(ImageSource source) async {
    final XFile? image = await _picker.pickImage(source: source);
    if (image == null) return;
    _handleFileSelected(image.path, image.name, 'image');
  }

  Future<void> _pickGeneralFile() async {
    final FilePickerResult? result = await FilePicker.platform.pickFiles();
    if (result == null || result.files.single.path == null) return;

    final path = result.files.single.path!;
    final name = result.files.single.name;
    final ext = p.extension(path).toLowerCase();

    String type = 'file';
    if (['.jpg', '.jpeg', '.png', '.gif', '.webp'].contains(ext)) {
      type = 'image';
    }

    _handleFileSelected(path, name, type);
  }

  Future<void> _handleFileSelected(
    String path,
    String name,
    String type,
  ) async {
    setState(() => _isUploading = true);

    final replyToId = _replyingTo?['server_id'];
    final replyToMsg = _replyingTo?['message'];
    setState(() => _replyingTo = null);

    await DatabaseHelper.instance.insertDownloadedMessage(
      partyId: widget.partyId,
      senderType: _isAdmin ? 'admin' : 'party',
      message: '',
      messageType: type,
      timestamp: DateTime.now().toIso8601String(),
      localFilePath: path,
      fileName: name,
      serverId: const Uuid().v4(),
      status: 0,
      replyToId: replyToId,
      replyToMsg: replyToMsg,
    );

    await CloudSyncService.uploadUnsynced();
    setState(() => _isUploading = false);

    // Auto-scroll to bottom
    if (_scrollController.hasClients) {
      _scrollController.animateTo(
        0,
        duration: const Duration(milliseconds: 300),
        curve: Curves.easeOut,
      );
    }
  }

  Widget _buildImage(String? path, String? fileName) {
    if (path == null) {
      return const Icon(Icons.broken_image, size: 40, color: Colors.grey);
    }

    if (path.startsWith('http')) {
      return InkWell(
        onTap: () => _openImageFullscreen(path, fileName ?? 'image.jpg'),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(8),
          child: Image.network(
            path,
            width: 200,
            height: 200,
            fit: BoxFit.cover,
            loadingBuilder: (context, child, progress) => progress == null
                ? child
                : const SizedBox(
                    width: 200,
                    height: 200,
                    child: Center(child: CircularProgressIndicator()),
                  ),
            errorBuilder: (context, error, stackTrace) => Container(
              width: 200,
              height: 200,
              color: Colors.grey[200],
              child: const Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Icon(Icons.broken_image, color: Colors.grey),
                  Text(
                    'Failed to load',
                    style: TextStyle(fontSize: 10, color: Colors.grey),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
    }

    final file = File(path);
    if (!file.existsSync()) {
      return const Icon(Icons.broken_image, size: 40, color: Colors.grey);
    }

    return InkWell(
      onTap: () {
        OpenFilex.open(path);
      },
      child: ClipRRect(
        borderRadius: BorderRadius.circular(8),
        child: Image.file(
          file,
          width: 200,
          height: 200,
          fit: BoxFit.cover,
          errorBuilder: (ctx, err, stack) =>
              const Icon(Icons.broken_image, size: 40, color: Colors.grey),
        ),
      ),
    );
  }

  void _openImageFullscreen(String url, String fileName) {
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (ctx) => Scaffold(
          backgroundColor: Colors.black,
          appBar: AppBar(
            backgroundColor: Colors.black,
            iconTheme: const IconThemeData(color: Colors.white),
            actions: [
              IconButton(
                icon: const Icon(Icons.download, color: Colors.white),
                onPressed: () {
                  _downloadAndOpen(url, fileName);
                },
              ),
            ],
          ),
          body: Center(child: InteractiveViewer(child: Image.network(url))),
        ),
      ),
    );
  }

  Future<void> _downloadAndOpen(String url, String fileName) async {
    try {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('Downloading $fileName...')));

      final dir =
          await getExternalStorageDirectory() ??
          await getApplicationDocumentsDirectory();

      // Look for public download folder first if android
      String savePath = '${dir.path}/$fileName';
      if (Platform.isAndroid) {
        savePath = '/storage/emulated/0/Download/$fileName';
        // Check if folder exists, if not fallback
        if (!Directory('/storage/emulated/0/Download').existsSync()) {
          savePath = '${dir.path}/$fileName';
        }
      }

      final file = File(savePath);

      final request = await HttpClient().getUrl(Uri.parse(url));
      final response = await request.close();
      await response.pipe(file.openWrite());

      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('File downloaded to Downloads!'),
          backgroundColor: Colors.green,
        ),
      );

      final res = await OpenFilex.open(file.path);
      if (res.type != ResultType.done && mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Cannot open file: ${res.message}')),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('Error downloading: $e')));
      }
    }
  }

  Widget _buildFileLink(String name, String? path) {
    IconData fileIcon = Icons.insert_drive_file;
    Color iconColor = Colors.grey;
    final lowerName = name.toLowerCase();

    if (lowerName.endsWith('.pdf')) {
      fileIcon = Icons.picture_as_pdf;
      iconColor = Colors.redAccent;
    } else if (lowerName.endsWith('.xlsx') ||
        lowerName.endsWith('.xls') ||
        lowerName.endsWith('.csv')) {
      fileIcon = Icons.table_chart;
      iconColor = Colors.green;
    } else if (lowerName.endsWith('.doc') || lowerName.endsWith('.docx')) {
      fileIcon = Icons.description;
      iconColor = Colors.blue;
    }

    return InkWell(
      onTap: () async {
        if (path == null) return;
        try {
          if (path.startsWith('http')) {
            await _downloadAndOpen(path, name);
          } else {
            final result = await OpenFilex.open(path);
            if (result.type != ResultType.done && mounted) {
              ScaffoldMessenger.of(context).showSnackBar(
                SnackBar(
                  content: Text('Could not open file: ${result.message}'),
                ),
              );
            }
          }
        } catch (e) {
          if (mounted) {
            ScaffoldMessenger.of(
              context,
            ).showSnackBar(SnackBar(content: Text('Error: $e')));
          }
        }
      },
      child: Container(
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: Colors.black.withValues(alpha: 0.04),
          borderRadius: BorderRadius.circular(8),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              padding: const EdgeInsets.all(8),
              decoration: BoxDecoration(
                color: iconColor.withValues(alpha: 0.1),
                borderRadius: BorderRadius.circular(8),
              ),
              child: Icon(fileIcon, size: 28, color: iconColor),
            ),
            const SizedBox(width: 12),
            Flexible(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    name,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontWeight: FontWeight.w500,
                      fontSize: 14,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    lowerName.split('.').last.toUpperCase(),
                    style: const TextStyle(fontSize: 10, color: Colors.grey),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
