import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'database_helper.dart';
import 'services/cloud_sync_service.dart';

class PartyPortalPage extends StatefulWidget {
  const PartyPortalPage({super.key});

  @override
  State<PartyPortalPage> createState() => _PartyPortalPageState();
}

class _PartyPortalPageState extends State<PartyPortalPage> {
  final dbHelper = DatabaseHelper.instance;
  final _supabase = Supabase.instance.client;
  final TextEditingController _searchController = TextEditingController();

  int _selectedTabIndex = 0; // 0: All, 1: Registered, 2: Unregistered
  bool _isSearching = false;
  String _searchQuery = '';

  Future<void> _logoutParty(String serverId) async {
    try {
      await CloudSyncService.updatePartyActiveStatus(serverId, false);
      if (mounted) _showToast('Logout signal sent');
    } catch (e) {
      if (mounted) _showToast('Error: $e', isError: true);
    }
  }

  Future<void> _toggleActive(String serverId, bool currentlyActive) async {
    try {
      await CloudSyncService.updatePartyActiveStatus(
        serverId,
        !currentlyActive,
      );
      if (mounted) {
        _showToast('Account ${currentlyActive ? 'Deactivated' : 'Activated'}');
      }
    } catch (e) {
      if (mounted) _showToast('Error: $e', isError: true);
    }
  }

  void _showToast(String message, {bool isError = false}) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          message,
          style: const TextStyle(
            fontWeight: FontWeight.w500,
            color: Colors.white,
          ),
        ),
        backgroundColor: isError ? Colors.red.shade700 : Colors.black87,
        behavior: SnackBarBehavior.floating,
        duration: const Duration(seconds: 2),
        margin: const EdgeInsets.all(16),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
      ),
    );
  }

  void _showBubbleMenu(
    BuildContext context,
    Map<String, dynamic> party,
    bool isActive,
    String? serverId,
  ) {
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
              contentPadding: const EdgeInsets.symmetric(vertical: 20),
              content: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Text(
                    'PARTY ACCESS',
                    style: TextStyle(
                      fontSize: 10,
                      fontWeight: FontWeight.w900,
                      color: Colors.grey,
                      letterSpacing: 2,
                    ),
                  ),
                  const SizedBox(height: 16),
                  _buildBubbleItem(
                    icon: Icons.edit_note_rounded,
                    label: 'Edit Party Details',
                    color: Colors.blueAccent,
                    onTap: () {
                      Navigator.pop(context);
                      _showEditPartyDialog(party);
                    },
                  ),
                  if (serverId != null) ...[
                    _buildBubbleItem(
                      icon: isActive
                          ? Icons.no_accounts_rounded
                          : Icons.check_circle_outline_rounded,
                      label: isActive ? 'Deactivate Access' : 'Activate Access',
                      color: isActive ? Colors.orange : Colors.green,
                      onTap: () {
                        Navigator.pop(context);
                        _toggleActive(serverId, isActive);
                      },
                    ),
                    _buildBubbleItem(
                      icon: Icons.phonelink_erase_rounded,
                      label: 'Force Cloud Logout',
                      color: Colors.redAccent,
                      onTap: () {
                        Navigator.pop(context);
                        _logoutParty(serverId);
                      },
                    ),
                  ],
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _buildBubbleItem({
    required IconData icon,
    required String label,
    required Color color,
    required VoidCallback onTap,
  }) {
    return ListTile(
      leading: Container(
        padding: const EdgeInsets.all(8),
        decoration: BoxDecoration(
          color: color.withOpacity(0.1),
          borderRadius: BorderRadius.circular(10),
        ),
        child: Icon(icon, color: color, size: 20),
      ),
      title: Text(
        label,
        style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 14),
      ),
      onTap: onTap,
    );
  }

  Future<void> _showEditPartyDialog(Map<String, dynamic> party) async {
    final nameController = TextEditingController(text: party['name']);
    final mobileController = TextEditingController(
      text: party['mobile']?.toString() ?? '',
    );
    final emailController = TextEditingController(
      text: party['email']?.toString() ?? '',
    );
    final passwordController = TextEditingController(
      text: party['password']?.toString() ?? '',
    );
    final formKey = GlobalKey<FormState>();

    final bool? saved = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        title: const Text(
          'Edit Information',
          style: TextStyle(fontWeight: FontWeight.bold),
        ),
        content: SingleChildScrollView(
          child: Form(
            key: formKey,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                _buildField(nameController, 'Name', Icons.person, caps: true),
                const SizedBox(height: 12),
                _buildField(
                  mobileController,
                  'Mobile',
                  Icons.phone,
                  digitOnly: true,
                  limit: 10,
                ),
                const SizedBox(height: 12),
                _buildField(
                  emailController,
                  'Email',
                  Icons.email,
                  keyboard: TextInputType.emailAddress,
                ),
                const SizedBox(height: 12),
                _buildField(
                  passwordController,
                  'PIN',
                  Icons.lock,
                  digitOnly: true,
                  limit: 4,
                ),
              ],
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('CANCEL'),
          ),
          TextButton(
            onPressed: () {
              if (formKey.currentState!.validate()) {
                Navigator.pop(context, true);
              }
            },
            child: const Text(
              'SAVE',
              style: TextStyle(fontWeight: FontWeight.bold),
            ),
          ),
        ],
      ),
    );

    if (saved == true) {
      final newName = nameController.text.trim();
      final newMobile = mobileController.text.trim();
      final newEmail = emailController.text.trim();
      final newPassword = passwordController.text.trim();

      await dbHelper.updatePartyInfo(
        party['id'] as int,
        name: newName,
        mobile: newMobile,
        email: newEmail,
        password: newPassword,
      );

      // Sync to Supabase instantly
      final String? serverId = party['server_id'];
      if (serverId != null) {
        await CloudSyncService.ensurePartyInCloud(
          party['id'] as int,
          newName,
          newPassword,
          mobile: newMobile,
          email: newEmail,
        );
      }

      _showToast('Successfully updated');
    }
  }

  Widget _buildField(
    TextEditingController controller,
    String label,
    IconData icon, {
    bool caps = false,
    bool digitOnly = false,
    int? limit,
    TextInputType? keyboard,
  }) {
    return TextFormField(
      controller: controller,
      textCapitalization: caps
          ? TextCapitalization.characters
          : TextCapitalization.none,
      keyboardType:
          keyboard ?? (digitOnly ? TextInputType.number : TextInputType.text),
      inputFormatters: [
        if (digitOnly) FilteringTextInputFormatter.digitsOnly,
        if (limit != null) LengthLimitingTextInputFormatter(limit),
      ],
      decoration: InputDecoration(
        labelText: label,
        prefixIcon: Icon(icon, size: 20),
        filled: true,
        fillColor: Colors.grey.withOpacity(0.03),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(15),
          borderSide: BorderSide(color: Colors.grey.shade200),
        ),
        contentPadding: const EdgeInsets.symmetric(
          horizontal: 16,
          vertical: 12,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.white,
      appBar: AppBar(
        elevation: 0,
        backgroundColor: Colors.white,
        leading: IconButton(
          icon: const Icon(
            Icons.arrow_back_ios_new_rounded,
            color: Colors.black,
            size: 20,
          ),
          onPressed: () => Navigator.pop(context),
        ),
        title: _isSearching
            ? TextField(
                controller: _searchController,
                autofocus: true,
                decoration: const InputDecoration(
                  hintText: 'Search Party...',
                  border: InputBorder.none,
                ),
                onChanged: (v) => setState(() => _searchQuery = v),
                style: const TextStyle(fontSize: 16, color: Colors.black87),
              )
            : const Text(
                'Party Portal',
                style: TextStyle(
                  color: Colors.black,
                  fontWeight: FontWeight.w800,
                  fontSize: 18,
                ),
              ),
        actions: [
          IconButton(
            icon: Icon(
              _isSearching ? Icons.close_rounded : Icons.search_rounded,
              color: Colors.black,
            ),
            onPressed: () {
              setState(() {
                if (_isSearching) {
                  _isSearching = false;
                  _searchQuery = '';
                  _searchController.clear();
                } else {
                  _isSearching = true;
                }
              });
            },
          ),
        ],
      ),
      body: StreamBuilder<List<Map<String, dynamic>>>(
        stream: dbHelper.getPartiesWithBalanceStream(),
        builder: (context, snapshot) {
          if (!snapshot.hasData) {
            return const Center(
              child: CircularProgressIndicator(color: Colors.blueAccent),
            );
          }

          final allParties = snapshot.data!;

          // Filter based on "Bubble" Tabs
          List<Map<String, dynamic>> tabFiltered;

          bool isMissing(Map p) {
            final m = p['mobile']?.toString() ?? '';
            final e = p['email']?.toString() ?? '';
            final pass = p['password']?.toString() ?? '';
            return m.isEmpty || e.isEmpty || pass.isEmpty;
          }

          if (_selectedTabIndex == 1) {
            // Registered
            tabFiltered = allParties.where((p) => !isMissing(p)).toList();
          } else if (_selectedTabIndex == 2) {
            // Unregistered
            tabFiltered = allParties.where((p) => isMissing(p)).toList();
          } else {
            // All
            tabFiltered = allParties;
          }

          final list = tabFiltered
              .where(
                (p) => p['name'].toString().toLowerCase().contains(
                  _searchQuery.toLowerCase(),
                ),
              )
              .toList();

          return Column(
            children: [
              Container(
                height: 50,
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: ListView(
                  scrollDirection: Axis.horizontal,
                  children: [
                    _buildBubbleTab(0, 'ALL'),
                    _buildBubbleTab(1, 'REGISTERED'),
                    _buildBubbleTab(2, 'UNREGISTERED'),
                  ],
                ),
              ),

              Expanded(
                child: ListView.builder(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 20,
                    vertical: 10,
                  ),
                  itemCount: list.length,
                  physics: const BouncingScrollPhysics(),
                  itemBuilder: (context, index) {
                    final party = list[index];
                    final serverId = party['server_id']?.toString();

                    // Listen to Supabase for real-time status
                    return StreamBuilder<List<Map<String, dynamic>>>(
                      stream: serverId != null
                          ? _supabase
                                .from('parties')
                                .stream(primaryKey: ['id'])
                                .eq('id', serverId)
                          : null,
                      builder: (context, fb) {
                        bool active = true;
                        if (fb.hasData && fb.data!.isNotEmpty) {
                          active = fb.data!.first['is_active'] ?? true;
                        }

                        return _PremiumPartyCard(
                          party: party,
                          active: active,
                          onLongPress: () =>
                              _showBubbleMenu(context, party, active, serverId),
                        );
                      },
                    );
                  },
                ),
              ),
            ],
          );
        },
      ),
    );
  }

  Widget _buildBubbleTab(int index, String label) {
    final bool isSelected = _selectedTabIndex == index;
    return GestureDetector(
      onTap: () => setState(() => _selectedTabIndex = index),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 200),
        margin: const EdgeInsets.only(right: 10, top: 8, bottom: 8),
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 0),
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: isSelected ? Colors.blueAccent : Colors.grey.shade100,
          borderRadius: BorderRadius.circular(25),
          boxShadow: isSelected
              ? [
                  BoxShadow(
                    color: Colors.blueAccent.withOpacity(0.3),
                    blurRadius: 8,
                    offset: const Offset(0, 4),
                  ),
                ]
              : [],
        ),
        child: Text(
          label,
          style: TextStyle(
            color: isSelected ? Colors.white : Colors.blueGrey,
            fontWeight: FontWeight.w900,
            fontSize: 11,
            letterSpacing: 0.5,
          ),
        ),
      ),
    );
  }
}

class _PremiumPartyCard extends StatelessWidget {
  final Map<String, dynamic> party;
  final bool active;
  final VoidCallback onLongPress;

  const _PremiumPartyCard({
    required this.party,
    required this.active,
    required this.onLongPress,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(20),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withOpacity(0.03),
            blurRadius: 15,
            offset: const Offset(0, 5),
          ),
        ],
        border: Border.all(color: Colors.grey.shade100, width: 1.2),
      ),
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          borderRadius: BorderRadius.circular(20),
          onLongPress: onLongPress,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Expanded(
                      child: Row(
                        children: [
                          Container(
                            width: 40,
                            height: 40,
                            decoration: BoxDecoration(
                              color: Colors.blue.shade50,
                              borderRadius: BorderRadius.circular(12),
                            ),
                            child: const Icon(
                              Icons.business_center_rounded,
                              color: Colors.blueAccent,
                              size: 20,
                            ),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  party['name'] ?? '',
                                  style: const TextStyle(
                                    fontWeight: FontWeight.w800,
                                    fontSize: 16,
                                    color: Colors.black87,
                                  ),
                                ),
                                const SizedBox(height: 2),
                                Row(
                                  children: [
                                    Container(
                                      width: 8,
                                      height: 8,
                                      decoration: BoxDecoration(
                                        color: active
                                            ? Colors.greenAccent.shade700
                                            : Colors.redAccent,
                                        shape: BoxShape.circle,
                                      ),
                                    ),
                                    const SizedBox(width: 6),
                                    Text(
                                      active ? 'ACTIVE' : 'DEACTIVATED',
                                      style: TextStyle(
                                        color: active
                                            ? Colors.greenAccent.shade700
                                            : Colors.redAccent,
                                        fontSize: 9,
                                        fontWeight: FontWeight.w900,
                                        letterSpacing: 0.5,
                                      ),
                                    ),
                                  ],
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                    IconButton(
                      icon: const Icon(
                        Icons.more_horiz_rounded,
                        color: Colors.blueAccent,
                      ),
                      onPressed: onLongPress,
                      tooltip: 'Access Options',
                      padding: EdgeInsets.zero,
                      constraints: const BoxConstraints(),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 8,
                  ),
                  decoration: BoxDecoration(
                    color: Colors.grey.shade50,
                    borderRadius: BorderRadius.circular(16),
                  ),
                  child: Column(
                    children: [
                      _DetailBar(
                        icon: Icons.phone_android_rounded,
                        label: 'MOBILE NO',
                        value: party['mobile']?.toString(),
                      ),
                      const Padding(
                        padding: EdgeInsets.symmetric(vertical: 6),
                        child: Divider(height: 1, color: Colors.black12),
                      ),
                      _DetailBar(
                        icon: Icons.alternate_email_rounded,
                        label: 'EMAIL',
                        value: party['email']?.toString(),
                      ),
                      const Padding(
                        padding: EdgeInsets.symmetric(vertical: 6),
                        child: Divider(height: 1, color: Colors.black12),
                      ),
                      _DetailBar(
                        icon: Icons.vpn_key_rounded,
                        label: 'PIN',
                        value: party['password']?.toString(),
                        isSecret: true,
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _DetailBar extends StatelessWidget {
  final IconData icon;
  final String label;
  final String? value;
  final bool isSecret;

  const _DetailBar({
    required this.icon,
    required this.label,
    this.value,
    this.isSecret = false,
  });

  @override
  Widget build(BuildContext context) {
    final bool isEmpty = value == null || value!.isEmpty;
    return Row(
      children: [
        Icon(icon, size: 14, color: Colors.blueGrey.shade300),
        const SizedBox(width: 8),
        Text(
          label,
          style: TextStyle(
            color: Colors.blueGrey.shade700,
            fontSize: 10,
            fontWeight: FontWeight.w800,
            letterSpacing: 1.0,
          ),
        ),
        const SizedBox(width: 4),
        Expanded(
          child: Text(
            isEmpty ? 'Not Set' : value!,
            style: TextStyle(
              color: isEmpty ? Colors.black12 : Colors.black87,
              fontSize: 12,
              fontWeight: FontWeight.bold,
              letterSpacing: isSecret ? 1.5 : 0,
            ),
            textAlign: TextAlign.right,
          ),
        ),
      ],
    );
  }
}
