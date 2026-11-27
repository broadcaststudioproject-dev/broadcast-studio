import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:device_info_plus/device_info_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';

class AdminSecurityConfig {
  static const String firebaseDbUrl =
      'https://kingjvr-admin-default-rtdb.asia-southeast1.firebasedatabase.app';

  // మీ రహస్య అడ్మిన్ PIN (దీన్ని మీకు నచ్చిన 4-6 అంకెలకు మార్చుకోండి)
  static const String masterAdminPin = '@5254';

  // అప్రూవ్ అయిన డివైస్‌కు ఇంటర్నెట్ లేకపోయినా పనిచేసే సమయం (గంటల్లో)
  static const int offlineGraceHours = 24;
}

class DeviceSecurityService {
  static Future> getDeviceDetails() async {
    final deviceInfo = DeviceInfoPlugin();
    String rawId = 'UNKNOWN';
    String model = 'Unknown Device';
    String platform = Platform.operatingSystem;

    try {
      if (Platform.isAndroid) {
        final info = await deviceInfo.androidInfo;
        rawId = '${info.brand}_${info.model}_${info.id}';
        model = '${info.brand} ${info.model}';
      } else if (Platform.isWindows) {
        final info = await deviceInfo.windowsInfo;
        rawId = info.deviceId.isNotEmpty ? info.deviceId : info.computerName;
        model = 'Windows PC (${info.computerName})';
      }
    } catch (_) {}

    final cleanId =
        'KJVR_${rawId.replaceAll(RegExp(r'[^A-Za-z0-9_-]'), '').toUpperCase()}';
    final shortId =
        cleanId.length > 24 ? cleanId.substring(0, 24) : cleanId;

    return {'id': shortId, 'model': model, 'platform': platform};
  }

  static Future<String> checkAccess(String deviceId) async {
    final prefs = await SharedPreferences.getInstance();
    try {
      final url = Uri.parse(
          '${AdminSecurityConfig.firebaseDbUrl}/devices/$deviceId.json');
      final res = await http.get(url).timeout(const Duration(seconds: 8));

      if (res.statusCode == 200) {
        if (res.body == 'null' || res.body.isEmpty) {
          await prefs.setBool('kjvr_approved', false);
          return 'not_registered';
        }
        final data = jsonDecode(res.body) as Map<String, dynamic>;
        final status = (data['status'] ?? 'pending').toString();

        if (status == 'approved' &&
            data['expiry'] != null &&
            data['expiry'].toString().isNotEmpty) {
          final expiryDate = DateTime.tryParse(data['expiry'].toString());
          if (expiryDate != null && DateTime.now().isAfter(expiryDate)) {
            await prefs.setBool('kjvr_approved', false);
            return 'expired';
          }
        }

        if (status == 'approved') {
          await prefs.setBool('kjvr_approved', true);
          await prefs.setInt(
              'kjvr_last_verified', DateTime.now().millisecondsSinceEpoch);
        } else {
          await prefs.setBool('kjvr_approved', false);
        }
        return status;
      }
    } catch (_) {
      final wasApproved = prefs.getBool('kjvr_approved') ?? false;
      final lastVerified = prefs.getInt('kjvr_last_verified') ?? 0;
      final diffHours =
          (DateTime.now().millisecondsSinceEpoch - lastVerified) / 3600000;
      if (wasApproved && diffHours <= AdminSecurityConfig.offlineGraceHours) {
        return 'approved';
      }
      return 'offline';
    }
    return 'error';
  }

  static Future<bool> sendApprovalRequest({
    required String deviceId,
    required String model,
    required String platform,
    required String userName,
  }) async {
    try {
      final url = Uri.parse(
          '${AdminSecurityConfig.firebaseDbUrl}/devices/$deviceId.json');
      final res = await http.put(
        url,
        headers: {'Content-Type': 'application/json'},
        body: jsonEncode({
          'deviceId': deviceId,
          'model': model,
          'platform': platform,
          'userName': userName.trim().isEmpty ? 'New User' : userName.trim(),
          'status': 'pending',
          'requestedAt': DateTime.now().toIso8601String(),
          'expiry': '',
        }),
      ); 
      return res.statusCode == 200;
    } catch (_) {
      return false;
    }
  }

  static Future> fetchAllDevices() async {
    final url = Uri.parse('${AdminSecurityConfig.firebaseDbUrl}/devices.json');
    final res = await http.get(url).timeout(const Duration(seconds: 10));
    if (res.statusCode == 200 && res.body != 'null') {
      return Map<String, dynamic>.from(jsonDecode(res.body));
    }
    return {};
  }

  static Future<bool> updateDeviceStatus(String deviceId, String status) async {
    final url = Uri.parse(
        '${AdminSecurityConfig.firebaseDbUrl}/devices/$deviceId.json');
    final res = await http.patch(
      url,
      headers: {'Content-Type': 'application/json'},
      body: jsonEncode({'status': status}),
    );
    return res.statusCode == 200;
  }

  static Future<bool> deleteDevice(String deviceId) async {
    final url = Uri.parse(
        '${AdminSecurityConfig.firebaseDbUrl}/devices/$deviceId.json');
    final res = await http.delete(url);
    return res.statusCode == 200;
  }
}

class SecurityGate extends StatefulWidget {
  final Widget child;
  const SecurityGate({super.key, required this.child});

  @override
  State<SecurityGate> createState() => _SecurityGateState();
}

class _SecurityGateState extends State<SecurityGate> {
  String _status = 'loading';
  String _deviceId = '';
  String _model = '';
  String _platform = '';
  final TextEditingController _nameCtrl = TextEditingController();

  @override
  void initState() {
    super.initState();
    _verify();
  }

  Future<void> _verify() async {
    setState(() => _status = 'loading');
    final info = await DeviceSecurityService.getDeviceDetails();
    _deviceId = info['id']!;
    _model = info['model']!;
    _platform = info['platform']!;
    final result = await DeviceSecurityService.checkAccess(_deviceId);
    if (mounted) setState(() => _status = result);
  }

  void _openAdminLogin() {
    final pinCtrl = TextEditingController();
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Security Admin Login'),
        content: TextField(
          controller: pinCtrl,
          obscureText: true,
          keyboardType: TextInputType.number,
          decoration: const InputDecoration(
            labelText: 'Master Admin PIN ఎంటర్ చేయండి',
            border: OutlineInputBorder(),
          ),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx), child: const Text('రద్దు')),
          ElevatedButton(
            onPressed: () {
              if (pinCtrl.text.trim() == AdminSecurityConfig.masterAdminPin) {
                Navigator.pop(ctx);
                Navigator.push(
                  context,
                  MaterialPageRoute(builder: (_) => const AdminControlPanel()),
                ).then((_) => _verify());
              } else {
                ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(content: Text('తప్పు PIN!')),
                );
              }
            },
            child: const Text('లాగిన్'),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (_status == 'approved') {
      return widget.child;
    }

    return Scaffold(
      backgroundColor: const Color(0xFF0D1117),
      body: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 420),
            child: Card(
              color: const Color(0xFF161B22),
              shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(16)),
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: _status == 'loading'
                    ? const Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          CircularProgressIndicator(color: Colors.amber),
                          SizedBox(height: 16),
                          Text('డివైస్ సెక్యూరిటీ చెక్ చేస్తోంది...',
                              style: TextStyle(color: Colors.white)),
                        ],
                      )
                    : Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          GestureDetector(
                            onLongPress: _openAdminLogin,
                            child: Icon(
                              _status == 'blocked'
                                  ? Icons.block
                                  : Icons.lock_outline,
                              size: 56,
                              color: _status == 'blocked'
                                  ? Colors.redAccent
                                  : Colors.amber,
                            ),
                          ),
                          const SizedBox(height: 12),
                          const Text(
                            'KINGJVR SECURITY LOCK',
                            style: TextStyle(
                                color: Colors.white,
                                fontSize: 18,
                                fontWeight: FontWeight.bold),
                          ),
                          const SizedBox(height: 8),
                          Text(
                            _status == 'pending'
                                ? 'మీ రిక్వెస్ట్ అడ్మిన్‌కు చేరింది. అప్రూవల్ కోసం వేచి ఉండండి.'
                                : _status == 'blocked'
                                    ? 'ఈ డివైస్‌ను అడ్మిన్ బ్లాక్ చేశారు.'
                                    : _status == 'expired'
                                        ? 'ఈ డివైస్ లైసెన్స్ గడువు ముగిసింది.'
                                        : _status == 'offline'
                                            ? 'ఇంటర్నెట్ కనెక్షన్ లేదు. ఆన్‌లైన్‌లోకి వచ్చి మళ్లీ ప్రయత్నించండి.'
                                            : 'ఈ డివైస్‌లో యాప్ వాడటానికి అడ్మిన్ పర్మిషన్ అవసరం.',
                            textAlign: TextAlign.center,
                            style: const TextStyle(color: Colors.white70),
                          ),
                          const SizedBox(height: 16),
                          Container(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 12, vertical: 10),
                            decoration: BoxDecoration(
                              color: Colors.black45,
                              borderRadius: BorderRadius.circular(8),
                            ),
                            child: Row(
                              children: [
                                Expanded(
                                  child: Text(
                                    'ID: $_deviceId',
                                    style: const TextStyle(
                                        color: Colors.amber,
                                        fontWeight: FontWeight.bold,
                                        fontSize: 13),
                                  ),
                                ),
                                IconButton(
                                  icon: const Icon(Icons.copy,
                                      color: Colors.white70, size: 18),
                                  onPressed: () {
                                    Clipboard.setData(
                                        ClipboardData(text: _deviceId));
                                    ScaffoldMessenger.of(context).showSnackBar(
                                      const SnackBar(
                                          content: Text('Device ID కాపీ అయింది')),
                                    );
                                  },
                                ),
                              ],
                            ),
                          ),
                          if (_status == 'not_registered') ...[
                            const SizedBox(height: 14),
                            TextField(
                              controller: _nameCtrl,
                              style: const TextStyle(color: Colors.white),
                              decoration: const InputDecoration(
                                labelText: 'మీ పేరు / ఛానల్ పేరు',
                                labelStyle: TextStyle(color: Colors.white60),
                                border: OutlineInputBorder(),
                              ),
                            ),
                            const SizedBox(height: 14),
                            SizedBox(
                              width: double.infinity,
                              child: ElevatedButton.icon(
                                icon: const Icon(Icons.send),
                                label: const Text(
                                    'అడ్మిన్ పర్మిషన్ రిక్వెస్ట్ పంపండి'),
                                onPressed: () async {
                                  final ok = await DeviceSecurityService
                                      .sendApprovalRequest(
                                    deviceId: _deviceId,
                                    model: _model,
                                    platform: _platform,
                                    userName: _nameCtrl.text,
                                  );
                                  if (ok) _verify();
                                },
                              ),
                            ),
                          ],
                          const SizedBox(height: 12),
                          OutlinedButton.icon(
                            icon: const Icon(Icons.refresh),
                            label: const Text('మళ్లీ చెక్ చేయండి'),
                            onPressed: _verify,
                          ),
                        ],
                      ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class AdminControlPanel extends StatefulWidget {
  const AdminControlPanel({super.key});

  @override
  State<AdminControlPanel> createState() => _AdminControlPanelState();
}

class _AdminControlPanelState extends State<AdminControlPanel> {
  Map<String, dynamic> _devices = {};
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    try {
      final data = await DeviceSecurityService.fetchAllDevices();
      if (mounted) setState(() => _devices = data);
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final entries = _devices.entries.toList();
    return Scaffold(
      appBar: AppBar(
        title: const Text('KingJVR Admin Control'),
        actions: [
          IconButton(icon: const Icon(Icons.refresh), onPressed: _load),
        ],
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : entries.isEmpty
              ? const Center(child: Text('ఇంకా ఎలాంటి డివైస్ రిక్వెస్ట్‌లు లేవు.'))
              : ListView.builder(
                  itemCount: entries.length,
                  itemBuilder: (ctx, i) {
                    final id = entries[i].key;
                    final d = Map<String, dynamic>.from(entries[i].value);
                    final status = d['status'] ?? 'pending';
                    return Card(
                      margin: const EdgeInsets.symmetric(
                          horizontal: 12, vertical: 6),
                      child: ListTile(
                        title: Text(
                            '${d['userName'] ?? 'User'} (${d['model'] ?? ''})'),
                        subtitle:
                            Text('ID: $id\nStatus: ${status.toUpperCase()}'),
                        isThreeLine: true,
                        trailing: Wrap(
                          spacing: 6,
                          children: [
                            if (status != 'approved')
                              IconButton(
                                tooltip: 'Approve',
                                icon: const Icon(Icons.check_circle,
                                    color: Colors.green),
                                onPressed: () async {
                                  await DeviceSecurityService
                                      .updateDeviceStatus(id, 'approved');
                                  _load();
                                },
                              ),
                            if (status != 'blocked')
                              IconButton(
                                tooltip: 'Block',
                                icon: const Icon(Icons.block,
                                    color: Colors.orange),
                                onPressed: () async {
                                  await DeviceSecurityService
                                      .updateDeviceStatus(id, 'blocked');
                                  _load();
                                },
                              ),
                            IconButton(
                              tooltip: 'Delete',
                              icon: const Icon(Icons.delete, color: Colors.red),
                              onPressed: () async {
                                await DeviceSecurityService.deleteDevice(id);
                                _load();
                              },
                            ),
                          ],
                        ),
                      ),
                    );
                  },
                ),
    );
  }
}
