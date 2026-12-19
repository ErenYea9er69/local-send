import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;

const _multicastAddress = '239.255.43.21';
const _discoveryPort = 45873;
const _apiPort = 45874;
const _multicastChannel = MethodChannel('com.lanbridge/multicast');

void main() {
  runApp(const LanBridgeApp());
}

class LanDevice {
  const LanDevice({
    required this.id,
    required this.name,
    required this.platform,
    required this.address,
    required this.port,
    this.lastSeen,
  });

  final String id;
  final String name;
  final String platform;
  final String address;
  final int port;
  final DateTime? lastSeen;

  factory LanDevice.fromJson(
    Map<String, dynamic> json, {
    String? sourceAddress,
  }) => LanDevice(
        id: json['id'] as String,
        name: json['name'] as String? ?? 'Unknown device',
        platform: json['platform'] as String? ?? 'unknown',
        // Prefer the source IP of the beacon. It identifies the interface that
        // actually sent this packet, which is more reliable on multi-NIC PCs.
        address: sourceAddress ?? (json['address'] as String),
        port: (json['port'] as num?)?.toInt() ?? _apiPort,
        lastSeen: DateTime.now(),
      );

  LanDevice copyWith({DateTime? lastSeen}) => LanDevice(
        id: id,
        name: name,
        platform: platform,
        address: address,
        port: port,
        lastSeen: lastSeen ?? this.lastSeen,
      );
}

class LanDiscoveryService {
  RawDatagramSocket? _socket;
  StreamSubscription<RawSocketEvent>? _subscription;
  final StreamController<List<LanDevice>> _controller =
      StreamController<List<LanDevice>>.broadcast();
  final Map<String, LanDevice> _devices = {};
  Timer? _pruneTimer;
  String error = '';
  bool _started = false;
  bool _androidMulticastLockHeld = false;

  Stream<List<LanDevice>> get devices => _controller.stream;

  Future<void> _setAndroidMulticastLock(bool enabled) async {
    if (!Platform.isAndroid || enabled == _androidMulticastLockHeld) return;
    await _multicastChannel.invokeMethod<void>(enabled ? 'acquire' : 'release');
    _androidMulticastLockHeld = enabled;
  }

  Future<void> setAppActive(bool active) async {
    if (!Platform.isAndroid || !_started) return;
    try {
      await _setAndroidMulticastLock(active);
    } catch (exception) {
      error = 'Android multicast access could not be updated: $exception';
      _emit();
    }
  }

  Future<void> start() async {
    try {
      if (Platform.isAndroid) {
        try {
          await _setAndroidMulticastLock(true);
        } catch (exception) {
          // Keep manual IP connections available if the native lock fails.
          error = 'Automatic discovery may be limited: $exception';
        }
      }
      _socket = await RawDatagramSocket.bind(
        InternetAddress.anyIPv4,
        _discoveryPort,
        reuseAddress: true,
      );
      _socket!.joinMulticast(InternetAddress(_multicastAddress));
      _subscription = _socket!.listen((event) {
        if (event != RawSocketEvent.read) return;
        Datagram? datagram;
        while ((datagram = _socket!.receive()) != null) {
          try {
            final decoded = jsonDecode(utf8.decode(datagram!.data));
            if (decoded is! Map<String, dynamic> ||
                decoded['protocol'] != 'lanbridge' ||
                decoded['version'] != 1) {
              continue;
            }
            final device = LanDevice.fromJson(
              decoded,
              sourceAddress: datagram!.address.address,
            );
            _devices[device.id] = device;
            _emit();
          } catch (_) {
            // Ignore malformed or unrelated LAN discovery packets.
          }
        }
      });
      _started = true;
      _pruneTimer = Timer.periodic(const Duration(seconds: 5), (_) {
        final cutoff = DateTime.now().subtract(const Duration(seconds: 12));
        _devices.removeWhere((_, device) =>
            device.lastSeen == null || device.lastSeen!.isBefore(cutoff));
        _emit();
      });
    } on SocketException catch (exception) {
      await _releaseAndroidMulticastLock();
      error = 'LAN discovery could not start: ${exception.message}';
      _emit();
    } catch (exception) {
      await _releaseAndroidMulticastLock();
      error = 'LAN discovery is unavailable on this device: $exception';
      _emit();
    }
  }

  void addManualDevice(String address) {
    final device = LanDevice(
      id: 'manual-${address.trim()}',
      name: 'Manual IP device',
      platform: 'unknown',
      address: address.trim(),
      port: _apiPort,
      lastSeen: DateTime.now(),
    );
    _devices[device.id] = device;
    _emit();
  }

  void _emit() {
    if (!_controller.isClosed) {
      _controller.add(List.unmodifiable(_devices.values.toList()
        ..sort((a, b) => a.name.compareTo(b.name))));
    }
  }

  Future<void> _releaseAndroidMulticastLock() async {
    try {
      await _setAndroidMulticastLock(false);
    } catch (_) {
      // Android releases the lock when the process exits.
    }
    _started = false;
  }

  Future<void> dispose() async {
    _pruneTimer?.cancel();
    await _subscription?.cancel();
    _socket?.close();
    await _releaseAndroidMulticastLock();
    await _controller.close();
  }
}

class PairingClient {
  static Future<String> pair(LanDevice device, String code, String mobileId) async {
    final platform = Platform.isAndroid ? 'android' : Platform.isIOS ? 'ios' : 'mobile';
    final name = Platform.isAndroid ? 'Android phone' : Platform.isIOS ? 'iPhone' : 'Mobile device';
    final response = await http
        .post(
          Uri.parse('http://${device.address}:${device.port}/api/v1/pair'),
          headers: {'Content-Type': 'application/json'},
          body: jsonEncode({
            'code': code.trim().toUpperCase(),
            'device_id': mobileId,
            'device_name': name,
            'platform': platform,
          }),
        )
        .timeout(const Duration(seconds: 8));
    if (response.statusCode != 200) {
      throw Exception(response.statusCode == 401
          ? 'The pairing code is wrong or has expired.'
          : 'Pairing failed (${response.statusCode}).');
    }
    final payload = jsonDecode(response.body) as Map<String, dynamic>;
    return payload['token'] as String;
  }

  static Future<List<Map<String, dynamic>>> sendFiles(
    LanDevice device,
    String token,
    List<PlatformFile> files,
  ) async {
    final request = http.MultipartRequest(
      'POST',
      Uri.parse('http://${device.address}:${device.port}/api/v1/files'),
    )..headers['Authorization'] = 'Bearer $token';

    for (final file in files) {
      final path = file.path;
      if (path == null) throw Exception('Could not read the selected file path: ${file.name}');
      request.files.add(await http.MultipartFile.fromPath('files', path, filename: file.name));
    }

    final streamed = await request.send().timeout(const Duration(minutes: 10));
    final response = await http.Response.fromStream(streamed);
    if (response.statusCode != 200) {
      throw Exception('Transfer failed (${response.statusCode}). Check that receiving is enabled on the PC.');
    }
    final payload = jsonDecode(response.body) as Map<String, dynamic>;
    return (payload['files'] as List<dynamic>).cast<Map<String, dynamic>>();
  }
}

class LanBridgeApp extends StatefulWidget {
  const LanBridgeApp({super.key});

  @override
  State<LanBridgeApp> createState() => _LanBridgeAppState();
}

class _LanBridgeAppState extends State<LanBridgeApp> with WidgetsBindingObserver {
  final _discovery = LanDiscoveryService();
  final _mobileId = List.generate(24, (_) => Random.secure().nextInt(16).toRadixString(16)).join();
  final _manualIpController = TextEditingController();
  StreamSubscription<List<LanDevice>>? _deviceSubscription;
  List<LanDevice> _devices = [];
  final Map<String, String> _tokens = {};
  final List<String> _activity = [];
  String _discoveryError = '';
  int _tab = 0;
  bool _busy = false;
  String? _selectedDeviceId;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _deviceSubscription = _discovery.devices.listen((devices) {
      if (!mounted) return;
      setState(() {
        _devices = devices;
        _discoveryError = _discovery.error;
      });
    });
    _discovery.start();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    unawaited(_discovery.setAppActive(state == AppLifecycleState.resumed));
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _deviceSubscription?.cancel();
    _discovery.dispose();
    _manualIpController.dispose();
    super.dispose();
  }

  void _log(String value) {
    setState(() => _activity.insert(0, '${TimeOfDay.now().format(context)}  $value'));
  }

  Future<void> _addManualDevice() async {
    final address = _manualIpController.text.trim();
    if (address.isEmpty || InternetAddress.tryParse(address) == null) {
      _showMessage('Enter a valid IPv4 address.');
      return;
    }
    _discovery.addManualDevice(address);
    _manualIpController.clear();
    _showMessage('Added $address');
  }

  Future<void> _sendToDevice(LanDevice device) async {
    final codeController = TextEditingController();
    final needsPairing = !_tokens.containsKey(device.id);
    if (needsPairing) {
      final accepted = await showDialog<bool>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          title: const Text('Pair with PC'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('Enter the temporary code shown on ${device.name}.'),
              const SizedBox(height: 14),
              TextField(
                controller: codeController,
                autofocus: true,
                textCapitalization: TextCapitalization.characters,
                decoration: const InputDecoration(labelText: 'Pairing code', hintText: '10 characters'),
              ),
            ],
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(dialogContext, false), child: const Text('Cancel')),
            FilledButton(onPressed: () => Navigator.pop(dialogContext, true), child: const Text('Pair')),
          ],
        ),
      );
      if (accepted != true) {
        codeController.dispose();
        return;
      }
      try {
        final token = await PairingClient.pair(device, codeController.text, _mobileId);
        _tokens[device.id] = token;
        _log('Paired with ${device.name}');
      } catch (exception) {
        _showMessage(exception.toString().replaceFirst('Exception: ', ''));
        codeController.dispose();
        return;
      }
      codeController.dispose();
    }

    final selection = await FilePicker.platform.pickFiles(allowMultiple: true, withData: false);
    if (selection == null || selection.files.isEmpty) return;

    setState(() => _busy = true);
    try {
      final saved = await PairingClient.sendFiles(device, _tokens[device.id]!, selection.files);
      final total = saved.fold<int>(0, (sum, file) => sum + ((file['bytes'] as num).toInt()));
      _log('Sent ${saved.length} file(s) to ${device.name}, ${_formatBytes(total)}');
      _showMessage('Transfer complete. SHA-256 checksums were generated on the PC.');
    } catch (exception) {
      _showMessage(exception.toString().replaceFirst('Exception: ', ''));
      _log('Transfer failed: ${device.name}');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _showMessage(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message)));
  }

  @override
  Widget build(BuildContext context) {
    final pages = [
      _homePage(),
      _sendPage(),
      _remotePage(),
      _activityPage(),
      _settingsPage(),
    ];
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      title: 'LanBridge',
      theme: ThemeData(
        brightness: Brightness.dark,
        colorScheme: ColorScheme.fromSeed(seedColor: const Color(0xffb7e879), brightness: Brightness.dark),
        scaffoldBackgroundColor: const Color(0xff101419),
        useMaterial3: true,
        inputDecorationTheme: InputDecorationTheme(
          filled: true,
          fillColor: const Color(0xff1a222b),
          border: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: BorderSide.none),
        ),
      ),
      home: Scaffold(
        body: SafeArea(child: pages[_tab]),
        bottomNavigationBar: NavigationBar(
          selectedIndex: _tab,
          onDestinationSelected: (value) => setState(() => _tab = value),
          destinations: const [
            NavigationDestination(icon: Icon(Icons.home_outlined), selectedIcon: Icon(Icons.home), label: 'Home'),
            NavigationDestination(icon: Icon(Icons.send_outlined), selectedIcon: Icon(Icons.send), label: 'Send'),
            NavigationDestination(icon: Icon(Icons.desktop_windows_outlined), selectedIcon: Icon(Icons.desktop_windows), label: 'Remote'),
            NavigationDestination(icon: Icon(Icons.history), label: 'Activity'),
            NavigationDestination(icon: Icon(Icons.settings_outlined), label: 'Settings'),
          ],
        ),
      ),
    );
  }

  Widget _homePage() => _pageScaffold(
        title: 'Your devices',
        subtitle: 'Direct connections on your local network.',
        children: [
          _statusCard(),
          const SizedBox(height: 22),
          _sectionHeader('Nearby PCs', '${_devices.length} found'),
          if (_devices.isEmpty) _emptyDevices() else ..._devices.map(_deviceTile),
          if (_discoveryError.isNotEmpty) _inlineWarning(_discoveryError),
        ],
      );

  Widget _sendPage() => _pageScaffold(
        title: 'Send files',
        subtitle: 'Choose a nearby PC and send files directly.',
        children: [
          _sectionHeader('Choose a destination', '${_devices.length} online'),
          if (_devices.isEmpty) _emptyDevices() else ..._devices.map((device) => _deviceTile(device, actionLabel: 'Choose')),
          const SizedBox(height: 18),
          const _InfoCard(icon: Icons.verified_user_outlined, title: 'Pairing is required', description: 'The PC displays a temporary code. Pair once per app session, then choose files to send.'),
          if (_busy) const Padding(padding: EdgeInsets.only(top: 18), child: LinearProgressIndicator()),
        ],
      );

  Widget _remotePage() => _pageScaffold(
        title: 'Remote control',
        subtitle: 'Remote access is not enabled in this starter build.',
        children: const [
          SizedBox(height: 14),
          _InfoCard(icon: Icons.lock_outline, title: 'Feature not implemented', description: 'Screen streaming, mouse and keyboard input, clipboard sync, PC approval, and secure remote sessions are not available yet. The app will not create a hidden or silent control connection.'),
        ],
      );

  Widget _activityPage() => _pageScaffold(
        title: 'Activity',
        subtitle: 'Recent actions in this app session.',
        children: _activity.isEmpty
            ? const [_InfoCard(icon: Icons.history, title: 'Nothing here yet', description: 'Successful pairings and transfers will appear here.')]
            : _activity.map((item) => Card(color: const Color(0xff19212a), child: ListTile(leading: const Icon(Icons.check_circle_outline, color: Color(0xffb7e879)), title: Text(item, style: const TextStyle(fontSize: 13))))).toList(),
      );

  Widget _settingsPage() => _pageScaffold(
        title: 'Settings',
        subtitle: 'Network and security details.',
        children: [
          const _InfoCard(icon: Icons.wifi, title: 'Local network only', description: 'LanBridge connects directly to private LAN addresses. It does not use an account, cloud storage, or relay server.'),
          const SizedBox(height: 15),
          const _InfoCard(icon: Icons.warning_amber_rounded, title: 'Prototype security', description: 'This starter uses unencrypted HTTP for its first transfer path. Do not send private files on an untrusted network. TLS and certificate pinning must come before release.'),
          const SizedBox(height: 20),
          const Text('Manual IP fallback', style: TextStyle(fontSize: 14, fontWeight: FontWeight.w700)),
          const SizedBox(height: 8),
          Row(children: [
            Expanded(child: TextField(controller: _manualIpController, keyboardType: TextInputType.number, decoration: const InputDecoration(hintText: '192.168.1.20'))),
            const SizedBox(width: 8),
            FilledButton(onPressed: _addManualDevice, child: const Text('Add')),
          ]),
        ],
      );

  Widget _pageScaffold({required String title, required String subtitle, required List<Widget> children}) => CustomScrollView(
        slivers: [
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(20, 26, 20, 28),
            sliver: SliverList.list(children: [
              Row(children: [
                Container(width: 38, height: 38, decoration: BoxDecoration(color: const Color(0xffb7e879), borderRadius: BorderRadius.circular(12)), child: const Icon(Icons.swap_horiz, color: Color(0xff17210e))),
                const SizedBox(width: 10),
                const Text('LanBridge', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
                const Spacer(),
                const Icon(Icons.wifi, color: Color(0xffb7e879), size: 18),
              ]),
              const SizedBox(height: 30),
              Text(title, style: const TextStyle(fontSize: 28, fontWeight: FontWeight.w800, letterSpacing: -0.8)),
              const SizedBox(height: 5),
              Text(subtitle, style: const TextStyle(color: Color(0xff9aa7b5), fontSize: 13)),
              const SizedBox(height: 24),
              ...children,
            ]),
          ),
        ],
      );

  Widget _statusCard() => Container(
        padding: const EdgeInsets.all(19),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(18),
          border: Border.all(color: const Color(0xff3a4938)),
          color: const Color(0xff1a2921),
        ),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          const Row(children: [Icon(Icons.hub_outlined, color: Color(0xffb7e879), size: 18), SizedBox(width: 8), Text('LOCAL NETWORK', style: TextStyle(color: Color(0xffc0e99a), fontWeight: FontWeight.w700, fontSize: 10, letterSpacing: 1.3))]),
          const SizedBox(height: 13),
          const Text('Ready to share', style: TextStyle(fontSize: 22, fontWeight: FontWeight.w800)),
          const SizedBox(height: 5),
          const Text('Find your PC and send files without cloud uploads.', style: TextStyle(color: Color(0xffaab8ae), fontSize: 12)),
          const SizedBox(height: 15),
          Row(children: [const Icon(Icons.circle, size: 7, color: Color(0xffb7e879)), const SizedBox(width: 7), Text(_devices.isEmpty ? 'Searching for PCs' : '${_devices.length} PC(s) detected', style: const TextStyle(fontSize: 11, color: Color(0xffb9d3a9)))]),
        ]),
      );

  Widget _sectionHeader(String title, String value) => Padding(
        padding: const EdgeInsets.only(bottom: 11),
        child: Row(children: [Text(title, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 15)), const Spacer(), Text(value, style: const TextStyle(color: Color(0xff8b98a6), fontSize: 11))]),
      );

  Widget _deviceTile(LanDevice device, {String actionLabel = 'Send'}) => Card(
        color: const Color(0xff1a222b),
        margin: const EdgeInsets.only(bottom: 9),
        child: ListTile(
          leading: Container(width: 42, height: 42, decoration: BoxDecoration(color: const Color(0xff2a3541), borderRadius: BorderRadius.circular(12)), child: const Icon(Icons.desktop_windows_outlined, color: Color(0xffc5d1dc))),
          title: Text(device.name, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13)),
          subtitle: Text('${device.platform}  ·  ${device.address}', style: const TextStyle(fontSize: 11, color: Color(0xff91a0ae))),
          trailing: FilledButton.tonal(onPressed: _busy ? null : () => _sendToDevice(device), child: Text(actionLabel)),
        ),
      );

  Widget _emptyDevices() => Container(
        padding: const EdgeInsets.all(20),
        decoration: BoxDecoration(color: const Color(0xff19212a), borderRadius: BorderRadius.circular(14), border: Border.all(color: const Color(0xff303b47))),
        child: const Column(children: [Icon(Icons.devices_other, size: 27, color: Color(0xff9aabba)), SizedBox(height: 10), Text('No PCs found yet', style: TextStyle(fontWeight: FontWeight.w700)), SizedBox(height: 5), Text('Check that your PC is running LanBridge and both devices use the same local network.', textAlign: TextAlign.center, style: TextStyle(color: Color(0xff91a0ae), fontSize: 11, height: 1.5))]),
      );

  Widget _inlineWarning(String message) => Padding(padding: const EdgeInsets.only(top: 12), child: Text(message, style: const TextStyle(color: Color(0xffffc27a), fontSize: 11)));
}

class _InfoCard extends StatelessWidget {
  const _InfoCard({required this.icon, required this.title, required this.description});
  final IconData icon;
  final String title;
  final String description;

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(color: const Color(0xff1a222b), border: Border.all(color: const Color(0xff303b47)), borderRadius: BorderRadius.circular(14)),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Icon(icon, color: const Color(0xffb7e879), size: 21),
          const SizedBox(width: 13),
          Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [Text(title, style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700)), const SizedBox(height: 6), Text(description, style: const TextStyle(color: Color(0xff96a4b1), fontSize: 11, height: 1.6))])),
        ]),
      );
}

String _formatBytes(int bytes) {
  if (bytes < 1024) return '$bytes B';
  if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(1)} KB';
  if (bytes < 1024 * 1024 * 1024) return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
  return '${(bytes / (1024 * 1024 * 1024)).toStringAsFixed(2)} GB';
}
