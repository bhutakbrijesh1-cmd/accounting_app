import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:flutter/services.dart';
import 'member_activity_logs_page.dart';
import 'services/notification_service.dart';
import 'services/permission_service.dart';

class ManageMembersPage extends StatefulWidget {
  const ManageMembersPage({super.key});

  @override
  State<ManageMembersPage> createState() => _ManageMembersPageState();
}

class _ManageMembersPageState extends State<ManageMembersPage> {
  final _supabase = Supabase.instance.client;
  final TextEditingController _searchController = TextEditingController();
  String _searchQuery = '';
  List<Map<String, dynamic>> _allMembers = [];
  bool _isLoading = true;

  @override
  void initState() {
    super.initState();
    _fetchMembers();
  }

  Future<void> _fetchMembers() async {
    try {
      final data = await _supabase
          .from('admin_members')
          .select()
          .order('created_at', ascending: false);
      if (mounted) {
        setState(() {
          _allMembers = List<Map<String, dynamic>>.from(data);
          _isLoading = false;
        });
      }
    } catch (e) {
      if (mounted) setState(() => _isLoading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(
        0xFFF8FAFC,
      ), // Lighter professional background
      appBar: AppBar(
        elevation: 0,
        backgroundColor: Colors.white,
        centerTitle: false,
        title: const Text(
          'Admin Team Management',
          style: TextStyle(
            color: Color(0xFF1E293B),
            fontWeight: FontWeight.w900,
            fontSize: 18,
          ),
        ),
        leading: IconButton(
          icon: const Icon(
            Icons.arrow_back_ios_new_rounded,
            color: Color(0xFF1E293B),
            size: 20,
          ),
          onPressed: () => Navigator.pop(context),
        ),
        actions: [
          IconButton(
            icon: const Icon(
              Icons.help_outline_rounded,
              color: Colors.blueAccent,
            ),
            onPressed: () => _showRoleGuide(),
          ),
          const SizedBox(width: 8),
        ],
      ),
      body: Column(
        children: [
          _buildSearchBar(),
          Expanded(
            child: _isLoading
                ? const Center(
                    child: CircularProgressIndicator(color: Colors.blueAccent),
                  )
                : Builder(
                    builder: (context) {
                      final members = _searchQuery.isEmpty
                          ? _allMembers
                          : _allMembers
                                .where(
                                  (m) =>
                                      m['name']
                                          .toString()
                                          .toLowerCase()
                                          .contains(
                                            _searchQuery.toLowerCase(),
                                          ) ||
                                      (m['email']
                                              ?.toString()
                                              .toLowerCase()
                                              .contains(
                                                _searchQuery.toLowerCase(),
                                              ) ??
                                          false) ||
                                      (m['mobile']?.toString().contains(
                                            _searchQuery,
                                          ) ??
                                          false),
                                )
                                .toList();

                      if (members.isEmpty) return _buildEmptyState();

                      return ListView.builder(
                        padding: const EdgeInsets.fromLTRB(20, 0, 20, 100),
                        itemCount: members.length,
                        itemBuilder: (context, index) =>
                            _buildMemberCard(members[index]),
                      );
                    },
                  ),
          ),
        ],
      ),
      floatingActionButton: FloatingActionButton.extended(
        backgroundColor: Colors.blueAccent,
        elevation: 8,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        icon: const Icon(
          Icons.person_add_alt_1_rounded,
          color: Colors.white,
          size: 20,
        ),
        label: const Text(
          'ADD MEMBER',
          style: TextStyle(
            color: Colors.white,
            fontWeight: FontWeight.w900,
            letterSpacing: 0.5,
          ),
        ),
        onPressed: () => _showAddOrEditMemberDialog(),
      ),
    );
  }

  Widget _buildSearchBar() {
    return Container(
      padding: const EdgeInsets.all(20),
      color: Colors.white,
      child: TextField(
        controller: _searchController,
        onChanged: (v) => setState(() => _searchQuery = v),
        decoration: InputDecoration(
          hintText: 'Search by name or email...',
          hintStyle: TextStyle(color: Colors.grey.shade400, fontSize: 14),
          prefixIcon: const Icon(
            Icons.search_rounded,
            color: Colors.blueAccent,
            size: 20,
          ),
          suffixIcon: _searchQuery.isNotEmpty
              ? IconButton(
                  icon: const Icon(Icons.close_rounded, size: 18),
                  onPressed: () {
                    _searchController.clear();
                    setState(() => _searchQuery = '');
                  },
                )
              : null,
          filled: true,
          fillColor: const Color(0xFFF1F5F9),
          border: OutlineInputBorder(
            borderRadius: BorderRadius.circular(14),
            borderSide: BorderSide.none,
          ),
          contentPadding: const EdgeInsets.symmetric(vertical: 0),
        ),
      ),
    );
  }

  Widget _buildEmptyState() {
    return Center(
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Container(
            padding: const EdgeInsets.all(24),
            decoration: BoxDecoration(
              color: Colors.blueAccent.withOpacity(0.05),
              shape: BoxShape.circle,
            ),
            child: Icon(
              Icons.group_add_rounded,
              size: 64,
              color: Colors.blueAccent.withOpacity(0.2),
            ),
          ),
          const SizedBox(height: 24),
          const Text(
            'Workspace is quiet...',
            style: TextStyle(
              color: Color(0xFF1E293B),
              fontWeight: FontWeight.w900,
              fontSize: 16,
            ),
          ),
          const SizedBox(height: 8),
          const Text(
            'No members match your search.',
            style: TextStyle(color: Colors.grey, fontSize: 13),
          ),
        ],
      ),
    );
  }

  Widget _buildErrorState(String error) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Text(
          '⚠️ Access Error: $error',
          textAlign: TextAlign.center,
          style: const TextStyle(color: Colors.redAccent, fontSize: 12),
        ),
      ),
    );
  }

  Widget _buildMemberCard(Map<String, dynamic> member) {
    final String roleId = (member['role'] ?? 'viewer').toString();
    Color roleColor = Colors.grey;
    IconData roleIcon = Icons.visibility_rounded;
    String roleName = 'OBSERVER';

    if (roleId == 'partner') {
      roleColor = const Color(0xFF8B5CF6); // Purple
      roleIcon = Icons.auto_awesome_rounded;
      roleName = 'PARTNER';
    } else if (roleId == 'manager') {
      roleColor = const Color(0xFF0EA5E9); // Blue
      roleIcon = Icons.manage_accounts_rounded;
      roleName = 'MANAGER';
    } else if (roleId == 'recorder') {
      roleColor = const Color(0xFF10B981); // Green
      roleIcon = Icons.post_add_rounded;
      roleName = 'RECORDER';
    }

    return Container(
      margin: const EdgeInsets.only(bottom: 16),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(24),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withOpacity(0.03),
            blurRadius: 10,
            offset: const Offset(0, 4),
          ),
        ],
        border: Border.all(color: const Color(0xFFF1F5F9)),
      ),
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          borderRadius: BorderRadius.circular(24),
          onTap: () => _showMemberOptions(member),
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Row(
              children: [
                Container(
                  width: 54,
                  height: 54,
                  decoration: BoxDecoration(
                    color: roleColor.withOpacity(0.1),
                    borderRadius: BorderRadius.circular(18),
                  ),
                  child: Icon(roleIcon, color: roleColor, size: 24),
                ),
                const SizedBox(width: 16),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        member['name'] ?? 'NA',
                        style: const TextStyle(
                          color: Color(0xFF1E293B),
                          fontWeight: FontWeight.w900,
                          fontSize: 15,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        member['email'] ?? member['mobile'] ?? '',
                        style: TextStyle(
                          color: Colors.blueGrey.shade400,
                          fontSize: 11,
                        ),
                      ),
                      const SizedBox(height: 8),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 4,
                        ),
                        decoration: BoxDecoration(
                          color: roleColor.withOpacity(0.1),
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: Text(
                          roleName,
                          style: TextStyle(
                            color: roleColor,
                            fontSize: 9,
                            fontWeight: FontWeight.w900,
                            letterSpacing: 0.8,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                const Icon(
                  Icons.more_vert_rounded,
                  color: Colors.grey,
                  size: 20,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  void _showMemberOptions(Map<String, dynamic> member) {
    HapticFeedback.heavyImpact();
    showGeneralDialog(
      context: context,
      barrierDismissible: true,
      barrierLabel: 'BubbleMenu',
      barrierColor: Colors.black12,
      transitionDuration: const Duration(milliseconds: 250),
      pageBuilder: (context, anim1, anim2) => const SizedBox(),
      transitionBuilder: (context, anim1, anim2, child) {
        return ScaleTransition(
          scale: CurvedAnimation(parent: anim1, curve: Curves.easeOutBack),
          child: FadeTransition(
            opacity: anim1,
            child: AlertDialog(
              backgroundColor: Colors.white,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(24),
              ),
              contentPadding: const EdgeInsets.symmetric(
                vertical: 24,
                horizontal: 16,
              ),
              content: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    member['name'].toString().toUpperCase(),
                    style: const TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.w900,
                      color: Color(0xFF1E293B),
                    ),
                  ),
                  const SizedBox(height: 4),
                  const Text(
                    'MEMBER ACCESSS',
                    style: TextStyle(
                      fontSize: 10,
                      fontWeight: FontWeight.bold,
                      color: Colors.grey,
                      letterSpacing: 1.5,
                    ),
                  ),
                  const SizedBox(height: 24),
                  if (PermissionService.canEditExistingMembers) ...[
                    _buildOptionTile(
                      icon: Icons.edit_rounded,
                      title: 'Edit Details',
                      subtitle: 'Update member info and role',
                      color: Colors.orange,
                      onTap: () {
                        Navigator.pop(context);
                        _showAddOrEditMemberDialog(member: member);
                      },
                    ),
                    _buildOptionTile(
                      icon: Icons.person_off_rounded,
                      title: 'Revoke Access',
                      subtitle: 'Permanently remove from admin team',
                      color: Colors.redAccent,
                      onTap: () {
                        Navigator.pop(context);
                        _showDeleteConfirm(member['id'], member['name']);
                      },
                    ),
                  ],
                  _buildOptionTile(
                    icon: Icons.history_rounded,
                    title: 'Activity Logs',
                    subtitle: 'View recent operations by this user',
                    color: Colors.blue,
                    onTap: () {
                      Navigator.pop(context);
                      Navigator.push(
                        context,
                        MaterialPageRoute(
                          builder: (context) => MemberActivityLogsPage(
                            memberId: member['id'].toString(),
                            memberName: member['name'].toString(),
                          ),
                        ),
                      );
                    },
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _buildOptionTile({
    required IconData icon,
    required String title,
    required String subtitle,
    required Color color,
    required VoidCallback onTap,
  }) {
    return ListTile(
      onTap: onTap,
      leading: Container(
        padding: const EdgeInsets.all(10),
        decoration: BoxDecoration(
          color: color.withOpacity(0.1),
          borderRadius: BorderRadius.circular(12),
        ),
        child: Icon(icon, color: color, size: 20),
      ),
      title: Text(
        title,
        style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 14),
      ),
      subtitle: Text(
        subtitle,
        style: const TextStyle(fontSize: 11, color: Colors.grey),
      ),
    );
  }

  void _showAddOrEditMemberDialog({Map<String, dynamic>? member}) {
    final bool isEdit = member != null;
    final nameController = TextEditingController(
      text: isEdit ? member['name'] : '',
    );
    final emailController = TextEditingController(
      text: isEdit ? member['email'] : '',
    );
    final mobileController = TextEditingController(
      text: isEdit ? member['mobile'] : '',
    );
    final passController = TextEditingController(
      text: isEdit ? member['password'] : '',
    );
    String selectedRole = isEdit ? (member['role'] ?? 'viewer') : 'viewer';
    bool isPinVisible = false;

    showGeneralDialog(
      context: context,
      barrierDismissible: true,
      barrierLabel: '',
      transitionDuration: const Duration(milliseconds: 200),
      pageBuilder: (context, anim1, anim2) => const SizedBox(),
      transitionBuilder: (context, anim1, anim2, child) => ScaleTransition(
        scale: anim1,
        child: FadeTransition(
          opacity: anim1,
          child: AlertDialog(
            backgroundColor: Colors.white,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(30),
            ),
            contentPadding: const EdgeInsets.all(24),
            title: Text(
              isEdit ? 'Edit Member' : 'Add Member',
              style: const TextStyle(fontWeight: FontWeight.w900),
            ),
            content: StatefulBuilder(
              builder: (context, setDialogState) => SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const SizedBox(height: 12), // Add spacing here
                    _buildDialogField(
                      nameController,
                      'Full Name',
                      Icons.person_rounded,
                    ),
                    const SizedBox(height: 12),
                    _buildDialogField(
                      emailController,
                      'Email / Business ID',
                      Icons.alternate_email_rounded,
                    ),
                    const SizedBox(height: 12),
                    _buildDialogField(
                      mobileController,
                      'Mobile (10 Digits)',
                      Icons.phone_iphone_rounded,
                      digits: true,
                      limit: 10,
                    ),
                    const SizedBox(height: 12),
                    _buildDialogField(
                      passController,
                      'Login PIN (4 Digits)',
                      Icons.lock_open_rounded,
                      digits: true,
                      limit: 4,
                      obscure: !isPinVisible,
                      suffixIcon: IconButton(
                        icon: Icon(
                          isPinVisible
                              ? Icons.visibility_off_rounded
                              : Icons.visibility_rounded,
                          color: Colors.grey,
                          size: 18,
                        ),
                        onPressed: () =>
                            setDialogState(() => isPinVisible = !isPinVisible),
                      ),
                    ),
                    const SizedBox(height: 24),
                    const Align(
                      alignment: Alignment.centerLeft,
                      child: Text(
                        'CHOOSE ROLE',
                        style: TextStyle(
                          fontSize: 9,
                          fontWeight: FontWeight.w900,
                          color: Colors.grey,
                          letterSpacing: 1,
                        ),
                      ),
                    ),
                    const SizedBox(height: 12),
                    _buildRoleSelectorField(selectedRole, () async {
                      final String? newRole = await _showRoleSelectionDialog(
                        selectedRole,
                      );
                      if (newRole != null) {
                        setDialogState(() => selectedRole = newRole);
                      }
                    }),
                  ],
                ),
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context),
                child: const Text(
                  'CANCEL',
                  style: TextStyle(
                    color: Colors.grey,
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ),
              ElevatedButton(
                style: ElevatedButton.styleFrom(
                  backgroundColor: Colors.blueAccent,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                ),
                onPressed: () async {
                  if (nameController.text.isEmpty ||
                      passController.text.isEmpty) {
                    return;
                  }
                  try {
                    final data = {
                      'name': nameController.text.trim().toUpperCase(),
                      'email': emailController.text.trim().toLowerCase(),
                      'mobile': mobileController.text.trim(),
                      'password': passController.text.trim(),
                      'role': selectedRole,
                    };
                    if (isEdit) {
                      await _supabase
                          .from('admin_members')
                          .update(data)
                          .eq('id', member['id']);
                      // 3. Notify the member in real-time (Primary via Supabase, Secondary via Push)
                      try {
                        final String recipient = member['name']
                            .toString()
                            .trim()
                            .toLowerCase();
                        await NotificationService.triggerNotification(
                          recipientId: recipient,
                          title: 'Access Role Updated',
                          body:
                              'Your role has been changed to ${selectedRole.toUpperCase()}',
                          type: 'role_update',
                          extraData: {'new_role': selectedRole.toUpperCase()},
                        ).timeout(const Duration(seconds: 15));
                      } catch (e) {
                        debugPrint(
                          'Secondary push notification failed (expected if member offline): $e',
                        );
                      }

                      // Even if push fails, the Supabase Realtime update happened (Step 2 above)
                      // The member's screen will update instantly via the stream.
                      if (mounted) {
                        Navigator.pop(context);
                        ScaffoldMessenger.of(context).showSnackBar(
                          SnackBar(
                            content: Text(
                              'Member "${member["name"]}" updated to $selectedRole successfully.',
                            ),
                            backgroundColor: Colors.green,
                          ),
                        );
                      }
                    } else {
                      await _supabase.from('admin_members').insert(data);
                    }
                    _fetchMembers();
                  } catch (e) {
                    ScaffoldMessenger.of(
                      context,
                    ).showSnackBar(SnackBar(content: Text('Error: $e')));
                  }
                },
                child: Text(isEdit ? 'UPDATE MEMBER' : 'SAVE MEMBER'),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildRoleSelectorField(String currentRole, VoidCallback onTap) {
    String roleName = 'OBSERVER';
    IconData icon = Icons.visibility_rounded;
    Color color = Colors.grey;
    if (currentRole == 'partner') {
      roleName = 'PARTNER';
      icon = Icons.auto_awesome_rounded;
      color = const Color(0xFF8B5CF6);
    } else if (currentRole == 'manager') {
      roleName = 'MANAGER';
      icon = Icons.manage_accounts_rounded;
      color = const Color(0xFF0EA5E9);
    } else if (currentRole == 'recorder') {
      roleName = 'RECORDER';
      icon = Icons.post_add_rounded;
      color = const Color(0xFF10B981);
    }

    return GestureDetector(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          color: const Color(0xFFF1F5F9),
          borderRadius: BorderRadius.circular(16),
        ),
        child: Row(
          children: [
            Container(
              padding: const EdgeInsets.all(8),
              decoration: BoxDecoration(
                color: color.withOpacity(0.1),
                borderRadius: BorderRadius.circular(10),
              ),
              child: Icon(icon, color: color, size: 24),
            ),
            const SizedBox(width: 16),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    'Assigned Role',
                    style: TextStyle(
                      fontSize: 10,
                      color: Colors.grey,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    roleName,
                    style: TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w900,
                      color: color,
                    ),
                  ),
                ],
              ),
            ),
            const Icon(Icons.keyboard_arrow_down_rounded, color: Colors.grey),
          ],
        ),
      ),
    );
  }

  Future<String?> _showRoleSelectionDialog(String currentRole) async {
    return showDialog<String>(
      context: context,
      builder: (context) {
        return AlertDialog(
          backgroundColor: Colors.white,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(30),
          ),
          contentPadding: const EdgeInsets.all(24),
          title: const Text(
            'SELECT ROLE',
            textAlign: TextAlign.center,
            style: TextStyle(
              fontWeight: FontWeight.w900,
              letterSpacing: 1,
              fontSize: 14,
            ),
          ),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Wrap(
                spacing: 12,
                runSpacing: 12,
                alignment: WrapAlignment.center,
                children: [
                  _bigRoleCard(
                    context,
                    'viewer',
                    'OBSERVER',
                    'View-only access',
                    Icons.visibility_rounded,
                    Colors.grey,
                    currentRole,
                  ),
                  _bigRoleCard(
                    context,
                    'recorder',
                    'RECORDER',
                    'View & Add entries',
                    Icons.post_add_rounded,
                    const Color(0xFF10B981),
                    currentRole,
                  ),
                  _bigRoleCard(
                    context,
                    'manager',
                    'MANAGER',
                    'Edit & Manage data',
                    Icons.manage_accounts_rounded,
                    const Color(0xFF0EA5E9),
                    currentRole,
                  ),
                  _bigRoleCard(
                    context,
                    'partner',
                    'PARTNER',
                    'Full admin access',
                    Icons.auto_awesome_rounded,
                    const Color(0xFF8B5CF6),
                    currentRole,
                  ),
                ],
              ),
              const SizedBox(height: 24),
              TextButton(
                onPressed: () => Navigator.pop(context),
                child: const Text(
                  'CANCEL',
                  style: TextStyle(
                    color: Colors.grey,
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _bigRoleCard(
    BuildContext context,
    String id,
    String title,
    String desc,
    IconData icon,
    Color color,
    String currentRole,
  ) {
    final bool isSelected = id == currentRole;
    return GestureDetector(
      onTap: () => Navigator.pop(context, id),
      child: Container(
        width: 110,
        height: 125,
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: isSelected ? color.withOpacity(0.08) : const Color(0xFFF8FAFC),
          borderRadius: BorderRadius.circular(20),
          border: Border.all(
            color: isSelected ? color : Colors.transparent,
            width: 2,
          ),
        ),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Container(
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(color: color, shape: BoxShape.circle),
              child: Icon(icon, color: Colors.white, size: 24),
            ),
            const SizedBox(height: 12),
            Text(
              title,
              style: TextStyle(
                fontWeight: FontWeight.w900,
                fontSize: 10,
                color: isSelected ? color : const Color(0xFF1E293B),
              ),
            ),
            const SizedBox(height: 4),
            Text(
              desc,
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 8, color: Colors.grey.shade500),
              maxLines: 2,
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildDialogField(
    TextEditingController controller,
    String label,
    IconData icon, {
    bool digits = false,
    bool obscure = false,
    int? limit,
    Widget? suffixIcon,
  }) {
    return TextField(
      controller: controller,
      obscureText: obscure,
      maxLength: limit,
      keyboardType: digits ? TextInputType.number : TextInputType.text,
      inputFormatters: [
        if (digits) FilteringTextInputFormatter.digitsOnly,
        if (limit != null) LengthLimitingTextInputFormatter(limit),
      ],
      decoration: InputDecoration(
        counterText: '',
        labelText: label,
        labelStyle: const TextStyle(fontSize: 12, color: Colors.grey),
        prefixIcon: Icon(icon, color: Colors.blueAccent, size: 18),
        suffixIcon: suffixIcon,
        filled: true,
        fillColor: const Color(0xFFF1F5F9),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: BorderSide.none,
        ),
      ),
    );
  }

  void _showRoleGuide() {
    showModalBottomSheet(
      context: context,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(30)),
      ),
      builder: (context) => Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'ROLE DEFINITIONS',
              style: TextStyle(
                fontWeight: FontWeight.w900,
                letterSpacing: 1,
                fontSize: 10,
                color: Colors.grey,
              ),
            ),
            const SizedBox(height: 20),
            _guideItem(
              Icons.visibility_rounded,
              'OBSERVER',
              'Read-only access to all dashboards and reports.',
              Colors.grey,
            ),
            _guideItem(
              Icons.post_add_rounded,
              'RECORDER',
              'Can view data and record new entries. No editing.',
              Colors.green,
            ),
            _guideItem(
              Icons.manage_accounts_rounded,
              'MANAGER',
              'Can view, add, and update all business data.',
              Colors.blue,
            ),
            _guideItem(
              Icons.auto_awesome_rounded,
              'PARTNER',
              'Full executive access (excluding Admin Control).',
              Colors.purple,
            ),
          ],
        ),
      ),
    );
  }

  Widget _guideItem(IconData icon, String title, String desc, Color color) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 16),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, color: color, size: 20),
          const SizedBox(width: 16),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: const TextStyle(fontWeight: FontWeight.bold),
                ),
                Text(
                  desc,
                  style: const TextStyle(color: Colors.grey, fontSize: 11),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  void _showDeleteConfirm(String id, String name) {
    showDialog(
      context: context,
      builder: (context) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        title: const Text('Revoke Access?'),
        content: Text(
          'Remove "$name" from your workspace? They will be logged out immediately.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('KEEP'),
          ),
          TextButton(
            onPressed: () async {
              await _supabase.from('admin_members').delete().eq('id', id);
              _fetchMembers();
              if (mounted) Navigator.pop(context);
            },
            child: const Text(
              'REMOVE',
              style: TextStyle(
                color: Colors.redAccent,
                fontWeight: FontWeight.bold,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
