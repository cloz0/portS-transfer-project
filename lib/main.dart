import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as path_util;
import 'package:path_provider/path_provider.dart';
import 'package:flutter/services.dart';

import 'bridge/api.dart';
import 'bridge/frb_generated.dart';

const _pairingPort = 39871;
const _androidFilesChannel = MethodChannel('ports/files');

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();

  String? rustProtocolVersion;
  String? rustStartupError;
  final platformName = _platformName();
  final localDeviceId = await _loadOrCreateDeviceId();
  final localDeviceName = 'portS-$platformName';
  try {
    await RustLib.init();
    rustProtocolVersion = await protocolVersion();
    await startLocalService(
      instanceName: localDeviceName,
      deviceId: localDeviceId,
      platform: platformName,
    );
  } catch (error) {
    rustStartupError = error.toString();
    debugPrint('Rust çekirdeği başlatılamadı: $error');
  }

  runApp(
    TransferApp(
      rustProtocolVersion: rustProtocolVersion,
      rustStartupError: rustStartupError,
      localDeviceId: localDeviceId,
      localDeviceName: localDeviceName,
    ),
  );
}

Future<String> _loadOrCreateDeviceId() async {
  final fallback = _newDeviceId();
  try {
    final directory = await getApplicationSupportDirectory();
    final file = File(path_util.join(directory.path, 'device-id'));
    if (await file.exists()) {
      final stored = (await file.readAsString()).trim();
      if (RegExp(r'^transfer-[0-9a-f]{32}$').hasMatch(stored)) {
        return stored;
      }
    }
    await directory.create(recursive: true);
    await file.writeAsString(fallback, flush: true);
  } catch (error) {
    debugPrint('Kalıcı cihaz kimliği oluşturulamadı: $error');
  }
  return fallback;
}

String _newDeviceId() {
  final bytes = List<int>.generate(
    16,
    (_) => math.Random.secure().nextInt(256),
  );
  final hex = bytes
      .map((byte) => byte.toRadixString(16).padLeft(2, '0'))
      .join();
  return 'transfer-$hex';
}

String _platformName() {
  return switch (defaultTargetPlatform) {
    TargetPlatform.android => 'Android',
    TargetPlatform.iOS => 'iOS',
    TargetPlatform.linux => 'Linux',
    TargetPlatform.macOS => 'macOS',
    TargetPlatform.windows => 'Windows',
    TargetPlatform.fuchsia => 'Fuchsia',
  };
}

String _platformFromDeviceName(String name) {
  final normalized = name.toLowerCase();
  if (normalized.contains('android')) return 'Android';
  if (normalized.contains('linux')) return 'Linux';
  if (normalized.contains('windows')) return 'Windows';
  if (normalized.contains('mac')) return 'macOS';
  return 'Bilinmeyen cihaz';
}

class TransferApp extends StatelessWidget {
  const TransferApp({
    super.key,
    this.rustProtocolVersion,
    this.rustStartupError,
    this.localDeviceId = 'test-device',
    this.localDeviceName = 'portS-Test',
  });

  final String? rustProtocolVersion;
  final String? rustStartupError;
  final String localDeviceId;
  final String localDeviceName;

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'portS',
      themeMode: ThemeMode.dark,
      theme: ThemeData(
        colorScheme: ColorScheme.fromSeed(
          seedColor: const Color(0xFF55D9F5),
          brightness: Brightness.dark,
        ),
        brightness: Brightness.dark,
        scaffoldBackgroundColor: const Color(0xFF070B1D),
        useMaterial3: true,
        fontFamily: 'Inter',
        appBarTheme: const AppBarTheme(
          backgroundColor: Colors.transparent,
          surfaceTintColor: Colors.transparent,
          elevation: 0,
        ),
        cardTheme: CardThemeData(
          color: const Color(0xFF10172D),
          surfaceTintColor: Colors.transparent,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.all(Radius.circular(18)),
            side: BorderSide(color: Color(0x1A8C98AA)),
          ),
        ),
      ),
      home: TransferHomePage(
        rustProtocolVersion: rustProtocolVersion,
        rustStartupError: rustStartupError,
        localDeviceId: localDeviceId,
        localDeviceName: localDeviceName,
      ),
    );
  }
}

class TransferHomePage extends StatelessWidget {
  const TransferHomePage({
    super.key,
    this.rustProtocolVersion,
    this.rustStartupError,
    required this.localDeviceId,
    required this.localDeviceName,
  });

  final String? rustProtocolVersion;
  final String? rustStartupError;
  final String localDeviceId;
  final String localDeviceName;

  @override
  Widget build(BuildContext context) {
    return DeviceDiscoveryPage(
      rustProtocolVersion: rustProtocolVersion,
      rustStartupError: rustStartupError,
      localDeviceId: localDeviceId,
      localDeviceName: localDeviceName,
    );
  }
}

class Device {
  const Device({
    required this.name,
    required this.platform,
    required this.address,
    required this.port,
    required this.deviceId,
    required this.isPaired,
  });

  final String name;
  final String platform;
  final String address;
  final int port;
  final String deviceId;
  final bool isPaired;

  factory Device.fromDiscovery(DiscoveredDevice device) {
    return Device(
      name: device.name,
      platform: device.platform,
      address: device.address,
      port: device.port,
      deviceId: device.deviceId,
      isPaired: false,
    );
  }

  Device copyWith({bool? isPaired}) {
    return Device(
      name: name,
      platform: platform,
      address: address,
      port: port,
      deviceId: deviceId,
      isPaired: isPaired ?? this.isPaired,
    );
  }
}

enum ConnectionVisualState { idle, scanning, connecting, connected, rejected }

Color _connectionAccent(ConnectionVisualState state) => switch (state) {
  ConnectionVisualState.connected => const Color(0xFF48E3A3),
  ConnectionVisualState.rejected => const Color(0xFFFF536D),
  ConnectionVisualState.connecting => const Color(0xFFB9A7FF),
  ConnectionVisualState.scanning => const Color(0xFFEAF8FF),
  ConnectionVisualState.idle => const Color(0xFF5B75FF),
};

Color _connectionSecondary(ConnectionVisualState state) => switch (state) {
  ConnectionVisualState.connected => const Color(0xFF9AF7CA),
  ConnectionVisualState.rejected => const Color(0xFFFFA0AE),
  ConnectionVisualState.connecting => const Color(0xFF55D9F5),
  ConnectionVisualState.scanning => const Color(0xFFBCEEFF),
  ConnectionVisualState.idle => const Color(0xFF16D7FF),
};

class DeviceDiscoveryPage extends StatefulWidget {
  const DeviceDiscoveryPage({
    super.key,
    this.rustProtocolVersion,
    this.rustStartupError,
    required this.localDeviceId,
    required this.localDeviceName,
  });

  final String? rustProtocolVersion;
  final String? rustStartupError;
  final String localDeviceId;
  final String localDeviceName;

  @override
  State<DeviceDiscoveryPage> createState() => _DeviceDiscoveryPageState();
}

class _DeviceDiscoveryPageState extends State<DeviceDiscoveryPage>
    with SingleTickerProviderStateMixin, WidgetsBindingObserver {
  List<Device> devices = const [];
  final Map<String, Device> knownDevices = {};
  bool isScanning = false;
  String? discoveryError;
  Timer? pairingPollTimer;
  Timer? filePollTimer;
  Timer? transferProgressTimer;
  final Set<String> seenPairingRequests = {};
  bool showingPairingDialog = false;
  bool isPairing = false;
  bool isSending = false;
  ConnectionVisualState visualState = ConnectionVisualState.idle;
  final Set<String> pairedDeviceIds = {};
  final Set<String> seenFileOffers = {};
  bool showingFileDialog = false;
  bool pollingFileOffers = false;
  bool pollingTransferProgress = false;
  bool appInBackground = false;
  String? pendingSharedFilePath;
  final Map<String, TransferProgress> transferProgressById = {};
  late final AnimationController connectionAnimationController;

  Device? selectedDevice;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    connectionAnimationController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1800),
    )..repeat();
    const MethodChannel('ports/share').setMethodCallHandler((call) async {
      if (call.method == 'sharedFile' && call.arguments is String) {
        await _handleSharedFile(call.arguments as String);
      }
    });
    unawaited(_loadInitialSharedFile());
    if (widget.rustProtocolVersion != null) {
      _scan();
      pairingPollTimer = Timer.periodic(
        const Duration(milliseconds: 500),
        (_) => _pollPairingRequests(),
      );
      filePollTimer = Timer.periodic(
        const Duration(milliseconds: 500),
        (_) => _pollFileOffers(),
      );
      transferProgressTimer = Timer.periodic(
        const Duration(milliseconds: 300),
        (_) => _pollTransferProgress(),
      );
    }
  }

  Future<void> _loadInitialSharedFile() async {
    try {
      final path = await const MethodChannel('ports/share')
          .invokeMethod<String>('getInitialSharedFile');
      if (path != null) await _handleSharedFile(path);
    } catch (error) {
      debugPrint('Paylaşılan dosya alınamadı: $error');
    }
  }

  Future<void> _handleSharedFile(String filePath) async {
    if (!mounted) return;
    pendingSharedFilePath = filePath;
    final device = selectedDevice;
    if (device != null && pairedDeviceIds.contains(device.deviceId)) {
      await _sendSharedFile(filePath);
      return;
    }
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text('Dosya hazır. Göndermek için eşleşmiş bir cihaz seçin.'),
      ),
    );
  }

  Future<void> _sendSharedFile(String filePath) async {
    final device = selectedDevice;
    if (device == null || !pairedDeviceIds.contains(device.deviceId)) return;
    if (!mounted) return;
    setState(() => isSending = true);
    try {
      await sendFile(deviceId: device.deviceId, path: filePath);
      pendingSharedFilePath = null;
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Paylaşılan dosya güvenli şekilde gönderildi.'),
        ),
      );
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('Dosya gönderilemedi: $error')));
    } finally {
      if (mounted) setState(() => isSending = false);
    }
  }

  void _selectDevice(Device device) {
    setState(() => selectedDevice = device);
    final sharedPath = pendingSharedFilePath;
    if (sharedPath != null && pairedDeviceIds.contains(device.deviceId)) {
      unawaited(_sendSharedFile(sharedPath));
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    pairingPollTimer?.cancel();
    filePollTimer?.cancel();
    transferProgressTimer?.cancel();
    if (widget.rustProtocolVersion != null) {
      unawaited(stopLocalService());
    }
    unawaited(_stopAndroidKeepAlive());
    connectionAnimationController.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    appInBackground = state != AppLifecycleState.resumed;
    if (state == AppLifecycleState.detached) {
      unawaited(stopLocalService());
      unawaited(_stopAndroidKeepAlive());
      return;
    }
    if (appInBackground && pairedDeviceIds.isNotEmpty) {
      unawaited(_startAndroidKeepAlive());
    }
    if (!appInBackground && widget.rustProtocolVersion != null) {
      unawaited(_pollPairingRequests());
      unawaited(_pollFileOffers());
      unawaited(_pollTransferProgress());
    }
  }

  Future<void> _scan() async {
    if (widget.rustProtocolVersion == null) return;

    setState(() {
      isScanning = true;
      discoveryError = null;
      visualState = ConnectionVisualState.scanning;
    });

    try {
      final discovered = await discoverDevices(timeoutMs: 4000);
      if (!mounted) return;
      setState(() {
        final discoveredDevices = discovered
            .where((device) => device.deviceId != widget.localDeviceId)
            .map(Device.fromDiscovery)
            .map(
              (device) => device.copyWith(
                isPaired: pairedDeviceIds.contains(device.deviceId),
              ),
            )
            .toList();
        final mergedDevices = <String, Device>{
          for (final device in discoveredDevices) device.deviceId: device,
        };
        for (final device in discoveredDevices) {
          knownDevices[device.deviceId] = device;
        }
        for (final deviceId in pairedDeviceIds) {
          final known = knownDevices[deviceId];
          if (known != null && !mergedDevices.containsKey(deviceId)) {
            mergedDevices[deviceId] = known.copyWith(isPaired: true);
          }
        }
        devices = mergedDevices.values.toList();
        if (selectedDevice != null) {
          selectedDevice = mergedDevices[selectedDevice!.deviceId];
        }
        isScanning = false;
        visualState = ConnectionVisualState.idle;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        isScanning = false;
        discoveryError = 'Cihaz keşfi başarısız: $error';
        visualState = ConnectionVisualState.rejected;
      });
    }
  }

  Future<void> _requestPairing() async {
    final device = selectedDevice;
    if (device == null) return;

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) {
        return AlertDialog(
          title: const Text('Eşleştirme isteği'),
          content: Text(
            '${device.name} cihazıyla eşleştirme başlatılacak.\n\n'
            'Şifreli bağlantı kurulacak. Karşı cihazdaki güvenlik kodunu '
            'kontrol etmeden isteği kabul etme.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Vazgeç'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('İstek gönder'),
            ),
          ],
        );
      },
    );

    if (confirmed != true || !mounted) return;
    setState(() {
      isPairing = true;
      visualState = ConnectionVisualState.connecting;
    });
    try {
      final securityCode = await sendPairingRequest(
        address: device.address,
        port: device.port,
        deviceId: widget.localDeviceId,
        deviceName: widget.localDeviceName,
      );
      if (mounted) {
        _markDevicePaired(device.deviceId);
        setState(() => visualState = ConnectionVisualState.connected);
      }
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            '${device.name} cihazıyla eşleşildi. Güvenlik kodu: $securityCode',
          ),
        ),
      );
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('İstek gönderilemedi: $error')));
      if (mounted) {
        setState(() => visualState = ConnectionVisualState.rejected);
      }
    } finally {
      if (mounted) setState(() => isPairing = false);
    }
  }

  Future<void> _pollPairingRequests() async {
    if (!mounted || appInBackground || widget.rustProtocolVersion == null) {
      return;
    }
    try {
      final requests = await pollPairingRequests();
      for (final request in requests) {
        if (seenPairingRequests.contains(request.requestId)) continue;
        seenPairingRequests.add(request.requestId);
        if (showingPairingDialog) continue;
        showingPairingDialog = true;
        await _showIncomingPairingRequest(request);
        showingPairingDialog = false;
      }
    } catch (error) {
      debugPrint('Pairing isteği okunamadı: $error');
    }
  }

  Future<void> _showIncomingPairingRequest(
    IncomingPairingRequest request,
  ) async {
    if (!mounted) return;
    var codeConfirmed = false;
    var accepted = await showDialog<bool>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setDialogState) => AlertDialog(
          title: const Text('Gelen eşleştirme isteği'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                '${request.deviceName} (${request.address}) cihazı eşleşmek istiyor.\n\n'
                'Güvenlik kodu: ${request.securityCode}\n\n'
                'Bu kodu karşı cihazdaki kodla karşılaştır. '
                'İsteği yalnızca kod aynıysa ve tanıdığın cihazdan geldiyse kabul et.',
              ),
              const SizedBox(height: 12),
              CheckboxListTile(
                contentPadding: EdgeInsets.zero,
                value: codeConfirmed,
                onChanged: (value) {
                  setDialogState(() => codeConfirmed = value ?? false);
                },
                title: const Text('Güvenlik kodunu karşılaştırdım'),
                controlAffinity: ListTileControlAffinity.leading,
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Reddet'),
            ),
            FilledButton(
              onPressed: codeConfirmed
                  ? () => Navigator.pop(context, true)
                  : null,
              child: const Text('Kabul et'),
            ),
          ],
        ),
      ),
    );
    if (!mounted || accepted == null) return;
    try {
      await respondToPairingRequest(
        requestId: request.requestId,
        accepted: accepted,
      );
      if (mounted) {
        if (accepted) {
          _upsertIncomingDevice(request);
          _markDevicePaired(request.deviceId);
        }
        setState(() {
          visualState = accepted
              ? ConnectionVisualState.connected
              : ConnectionVisualState.rejected;
        });
      }
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            accepted
                ? 'İstek kabul edildi; şifreli kanal hazır.'
                : 'Eşleştirme isteği reddedildi.',
          ),
        ),
      );
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Güvenli cevap gönderilemedi: $error')),
      );
    }
  }

  void _markDevicePaired(String deviceId) {
    pairedDeviceIds.add(deviceId);
    unawaited(_startAndroidKeepAlive());
    if (selectedDevice?.deviceId == deviceId) {
      selectedDevice = selectedDevice?.copyWith(isPaired: true);
    }
    devices = devices
        .map(
          (device) => device.deviceId == deviceId
              ? device.copyWith(isPaired: true)
              : device,
        )
        .toList();
    final known = knownDevices[deviceId];
    if (known != null) knownDevices[deviceId] = known.copyWith(isPaired: true);
  }

  void _upsertIncomingDevice(IncomingPairingRequest request) {
    final device = Device(
      name: request.deviceName,
      platform: _platformFromDeviceName(request.deviceName),
      address: request.address,
      port: _pairingPort,
      deviceId: request.deviceId,
      isPaired: false,
    );
    knownDevices[device.deviceId] = device;
    final index = devices.indexWhere(
      (item) => item.deviceId == device.deviceId,
    );
    if (index == -1) {
      devices = [...devices, device];
    } else {
      devices[index] = device;
    }
  }

  void _markDeviceUnpaired(String deviceId) {
    pairedDeviceIds.remove(deviceId);
    if (pairedDeviceIds.isEmpty) unawaited(_stopAndroidKeepAlive());
    final known = knownDevices[deviceId];
    if (known != null) knownDevices[deviceId] = known.copyWith(isPaired: false);
    devices = devices
        .map(
          (device) => device.deviceId == deviceId
              ? device.copyWith(isPaired: false)
              : device,
        )
        .toList();
    if (selectedDevice?.deviceId == deviceId) {
      selectedDevice = selectedDevice?.copyWith(isPaired: false);
      visualState = ConnectionVisualState.idle;
    }
  }

  Future<void> _pollFileOffers() async {
    if (!mounted ||
        appInBackground ||
        widget.rustProtocolVersion == null ||
        pollingFileOffers) {
      return;
    }
    pollingFileOffers = true;
    try {
      final offers = await pollFileOffers();
      for (final offer in offers) {
        if (seenFileOffers.contains(offer.requestId)) continue;
        seenFileOffers.add(offer.requestId);
        if (pairedDeviceIds.contains(offer.deviceId)) {
          unawaited(_autoAcceptIncomingFileOffer(offer));
          continue;
        }
        if (showingFileDialog) continue;
        showingFileDialog = true;
        await _showIncomingFileOffer(offer);
        showingFileDialog = false;
      }
      final events = await pollSessionEvents();
      for (final event in events) {
        if ((event.kind != 'forgotten' && event.kind != 'disconnected') ||
            !mounted) {
          continue;
        }
        setState(() => _markDeviceUnpaired(event.deviceId));
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              event.kind == 'forgotten'
                  ? 'Karşı cihaz eşleşmeyi kaldırdı.'
                  : 'Cihaz bağlantısı kapandı.',
            ),
          ),
        );
      }
    } catch (error) {
      debugPrint('Dosya teklifi okunamadı: $error');
    } finally {
      pollingFileOffers = false;
    }
  }

  Future<void> _pollTransferProgress() async {
    if (!mounted ||
        appInBackground ||
        widget.rustProtocolVersion == null ||
        pollingTransferProgress) {
      return;
    }
    pollingTransferProgress = true;
    try {
      final progress = await pollTransferProgress();
      if (!mounted) return;
      setState(() {
        transferProgressById
          ..clear()
          ..addEntries(progress.map((item) => MapEntry(item.transferId, item)));
      });
    } catch (error) {
      debugPrint('Aktarım ilerlemesi okunamadı: $error');
    } finally {
      pollingTransferProgress = false;
    }
  }

  Future<void> _cancelTransfer(TransferProgress transfer) async {
    try {
      await cancelTransfer(transferId: transfer.transferId);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Aktarım iptal ediliyor: ${transfer.fileName}')),
      );
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Aktarım iptal edilemedi: $error')),
      );
    }
  }

  Future<void> _showIncomingFileOffer(IncomingFileOffer offer) async {
    if (!mounted) return;
    final accepted = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Gelen dosya'),
        content: Text(
          '${offer.fileName}\n\n'
          '${_formatFileSize(offer.fileSize)} boyutunda dosya alınmak isteniyor.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Reddet'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Kaydet'),
          ),
        ],
      ),
    );
    if (!mounted) return;
    if (accepted != true) {
      await respondToFileOffer(
        requestId: offer.requestId,
        destinationPath: '',
        accepted: false,
      );
      return;
    }
    await _receiveIncomingFile(offer, automatic: false);
  }

  Future<void> _autoAcceptIncomingFileOffer(IncomingFileOffer offer) async {
    try {
      await _receiveIncomingFile(offer, automatic: true);
    } catch (error) {
      debugPrint('Eşleşmiş cihazdan dosya alınamadı: $error');
    }
  }

  Future<void> _receiveIncomingFile(
    IncomingFileOffer offer, {
    required bool automatic,
  }) async {
    var destinationPath = '';
    var temporaryAndroidPath = '';
    String? androidTreeUri;
    if (automatic) {
      if (defaultTargetPlatform == TargetPlatform.android) {
        androidTreeUri = await _loadOrChooseAndroidReceiveDirectory();
        if (androidTreeUri == null) {
          await respondToFileOffer(
            requestId: offer.requestId,
            destinationPath: '',
            accepted: false,
          );
          return;
        }
        final temporaryDirectory = await getTemporaryDirectory();
        destinationPath = await _availableReceivePath(
          temporaryDirectory,
          offer.fileName,
        );
      } else {
        final directory = await _loadOrChooseReceiveDirectory();
        if (directory == null) {
          await respondToFileOffer(
            requestId: offer.requestId,
            destinationPath: '',
            accepted: false,
          );
          return;
        }
        destinationPath = await _availableReceivePath(
          directory,
          offer.fileName,
        );
      }
    } else if (defaultTargetPlatform == TargetPlatform.android) {
      final root =
          await getExternalStorageDirectory() ??
          await getApplicationDocumentsDirectory();
      final directory = Directory(path_util.join(root.path, 'portS'));
      await directory.create(recursive: true);
      destinationPath = await _availableReceivePath(directory, offer.fileName);
      if (!automatic && defaultTargetPlatform == TargetPlatform.android) {
        temporaryAndroidPath = destinationPath;
      }
    } else {
      final directory = await FilePicker.platform.getDirectoryPath(
        dialogTitle: 'Dosyanın kaydedileceği klasörü seç',
      );
      if (directory != null) {
        destinationPath = await _availableReceivePath(
          Directory(directory),
          offer.fileName,
        );
      }
    }
    if (destinationPath.isEmpty) {
      await respondToFileOffer(
        requestId: offer.requestId,
        destinationPath: '',
        accepted: false,
      );
      return;
    }

    await respondToFileOffer(
      requestId: offer.requestId,
      destinationPath: destinationPath,
      accepted: true,
    );
    if (androidTreeUri != null) {
      try {
        final savedName = await _androidFilesChannel.invokeMethod<String>(
          'copyFileToDirectory',
          {
            'treeUri': androidTreeUri,
            'sourcePath': destinationPath,
            'fileName': offer.fileName,
          },
        );
        await File(destinationPath).delete();
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              'Dosya telefonda kaydedildi: ${savedName ?? offer.fileName}',
            ),
          ),
        );
        return;
      } catch (error) {
        try {
          await File(destinationPath).delete();
        } catch (_) {
          // The transfer error is the useful failure to report.
        }
        throw Exception('Android dosya klasörüne yazılamadı: $error');
      }
    }
    if (!mounted) return;
    if (!automatic && temporaryAndroidPath.isNotEmpty) {
      final temporaryFile = File(temporaryAndroidPath);
      final fileSize = await temporaryFile.length();
      if (fileSize <= 64 * 1024 * 1024) {
        final bytes = await temporaryFile.readAsBytes();
        final exportedPath = await FilePicker.platform.saveFile(
          fileName: offer.fileName,
          bytes: bytes,
        );
        if (exportedPath != null && exportedPath.isNotEmpty) {
          await temporaryFile.delete();
          if (!mounted) return;
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text('Dosya kaydedildi: $exportedPath')),
          );
          return;
        }
      }
    }
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          automatic
              ? 'Dosya otomatik olarak alındı: $destinationPath'
              : 'Dosya alındı: $destinationPath',
        ),
      ),
    );
  }

  Future<Directory?> _loadOrChooseReceiveDirectory() async {
    try {
      final supportDirectory = await getApplicationSupportDirectory();
      final settingFile = File(
        path_util.join(supportDirectory.path, 'receive-directory'),
      );
      if (await settingFile.exists()) {
        final storedPath = (await settingFile.readAsString()).trim();
        if (storedPath.isNotEmpty) {
          final storedDirectory = Directory(storedPath);
          if (await storedDirectory.exists()) return storedDirectory;
        }
      }

      final selectedPath = await FilePicker.platform.getDirectoryPath(
        dialogTitle: 'Gelen dosyaların kaydedileceği klasörü seç',
      );
      if (selectedPath == null || selectedPath.isEmpty) return null;
      final selectedDirectory = Directory(selectedPath);
      await selectedDirectory.create(recursive: true);
      await supportDirectory.create(recursive: true);
      await settingFile.writeAsString(selectedDirectory.path, flush: true);
      return selectedDirectory;
    } catch (error) {
      debugPrint('Gelen dosya klasörü seçilemedi: $error');
      return null;
    }
  }

  Future<String?> _loadOrChooseAndroidReceiveDirectory() async {
    try {
      final supportDirectory = await getApplicationSupportDirectory();
      final settingFile = File(
        path_util.join(supportDirectory.path, 'receive-directory'),
      );
      if (await settingFile.exists()) {
        final storedUri = (await settingFile.readAsString()).trim();
        if (storedUri.startsWith('content://')) return storedUri;
      }

      final selectedUri = await _androidFilesChannel.invokeMethod<String>(
        'chooseReceiveDirectory',
      );
      if (selectedUri == null || selectedUri.isEmpty) return null;
      await supportDirectory.create(recursive: true);
      await settingFile.writeAsString(selectedUri, flush: true);
      return selectedUri;
    } catch (error) {
      debugPrint('Android gelen dosya klasörü seçilemedi: $error');
      return null;
    }
  }

  Future<String> _availableReceivePath(
    Directory directory,
    String fileName,
  ) async {
    final extension = path_util.extension(fileName);
    final stem = path_util.basenameWithoutExtension(fileName);
    var candidate = path_util.join(directory.path, fileName);
    for (var index = 1; await File(candidate).exists(); index++) {
      candidate = path_util.join(directory.path, '$stem ($index)$extension');
    }
    return candidate;
  }

  Future<void> _sendFile() async {
    final device = selectedDevice;
    if (device == null || !pairedDeviceIds.contains(device.deviceId)) return;
    final result = await FilePicker.platform.pickFiles(
      allowMultiple: false,
      withData: false,
    );
    final path = result?.files.single.path;
    if (path == null || !mounted) return;
    await _sendSharedFile(path);
  }

  Future<void> _startAndroidKeepAlive() async {
    if (defaultTargetPlatform != TargetPlatform.android) return;
    try {
      await const MethodChannel('ports/keepalive').invokeMethod<void>('start');
    } catch (error) {
      debugPrint('Android bağlantı koruması başlatılamadı: $error');
    }
  }

  Future<void> _stopAndroidKeepAlive() async {
    if (defaultTargetPlatform != TargetPlatform.android) return;
    try {
      await const MethodChannel('ports/keepalive').invokeMethod<void>('stop');
    } catch (error) {
      debugPrint('Android bağlantı koruması durdurulamadı: $error');
    }
  }

  Future<void> _forgetSelectedDevice() async {
    final device = selectedDevice;
    if (device == null) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Eşleşmeyi kaldır'),
        content: Text('${device.name} cihazıyla eşleşme kaldırılacak.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Vazgeç'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Kaldır'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    try {
      await forgetDevice(deviceId: device.deviceId);
      if (!mounted) return;
      setState(() {
        _markDeviceUnpaired(device.deviceId);
      });
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('Eşleşme kaldırıldı.')));
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('Eşleşme kaldırılamadı: $error')));
    }
  }

  String _formatFileSize(BigInt bytes) {
    return _formatReadableBytes(bytes);
  }

  @override
  Widget build(BuildContext context) {
    final selectedIsPaired =
        selectedDevice != null &&
        (pairedDeviceIds.contains(selectedDevice!.deviceId) ||
            selectedDevice!.isPaired);
    return Scaffold(
      appBar: AppBar(titleSpacing: 20, title: const _Wordmark()),
      body: RefreshIndicator(
        color: const Color(0xFFEAF8FF),
        backgroundColor: const Color(0xFF1B2330),
        displacement: 32,
        onRefresh: _scan,
        child: Stack(
          children: [
            Positioned.fill(
              child: IgnorePointer(
                child: AnimatedSwitcher(
                  duration: const Duration(milliseconds: 720),
                  switchInCurve: Curves.easeOutCubic,
                  switchOutCurve: Curves.easeInCubic,
                  child: _AmbientNetworkBackground(
                    key: ValueKey(visualState),
                    animation: connectionAnimationController,
                    state: visualState,
                  ),
                ),
              ),
            ),
            ListView(
              physics: const AlwaysScrollableScrollPhysics(
                parent: BouncingScrollPhysics(),
              ),
              padding: const EdgeInsets.fromLTRB(20, 8, 20, 32),
              children: [
                LayoutBuilder(
                  builder: (context, constraints) {
                    final wide = constraints.maxWidth >= 720;
                    final hero = _ConnectionHero(
                      animation: connectionAnimationController,
                      state: visualState,
                      deviceCount: devices.length,
                    );
                    final intro = Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Move files. Move freely.',
                          style: Theme.of(context).textTheme.headlineSmall
                              ?.copyWith(
                                fontWeight: FontWeight.w700,
                                color: const Color(0xFFF4F7FC),
                              ),
                        ),
                        const SizedBox(height: 8),
                        Text(
                          'Aynı ağdaki cihazları bul, güvenli bir bağlantıyla eşleş.',
                          style: Theme.of(context).textTheme.bodyMedium
                              ?.copyWith(
                                color: const Color(0xFF8C98AA),
                                height: 1.45,
                              ),
                        ),
                        const SizedBox(height: 18),
                        _StatusPill(
                          ready: widget.rustProtocolVersion != null,
                          label: widget.rustProtocolVersion == null
                              ? 'Bağlantı servisi hazır değil'
                              : 'Yerel bağlantı aktif',
                        ),
                      ],
                    );
                    return wide
                        ? Row(
                            crossAxisAlignment: CrossAxisAlignment.center,
                            children: [
                              Expanded(child: intro),
                              const SizedBox(width: 24),
                              Expanded(
                                child: Center(
                                  child: AnimatedSwitcher(
                                    duration: const Duration(milliseconds: 620),
                                    switchInCurve: Curves.easeOutCubic,
                                    switchOutCurve: Curves.easeInCubic,
                                    child: KeyedSubtree(child: hero),
                                  ),
                                ),
                              ),
                            ],
                          )
                        : Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              intro,
                              const SizedBox(height: 12),
                              Center(
                                child: AnimatedSwitcher(
                                  duration: const Duration(milliseconds: 620),
                                  switchInCurve: Curves.easeOutCubic,
                                  switchOutCurve: Curves.easeInCubic,
                                  child: KeyedSubtree(child: hero),
                                ),
                              ),
                            ],
                          );
                  },
                ),
                if (widget.rustStartupError != null) ...[
                  const SizedBox(height: 8),
                  Card(
                    color: const Color(0x33FF647C),
                    child: Padding(
                      padding: const EdgeInsets.all(12),
                      child: SelectableText(
                        widget.rustStartupError!,
                        style: const TextStyle(color: Color(0xFFFFB4C0)),
                      ),
                    ),
                  ),
                ],
                const SizedBox(height: 28),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text(
                      'Yakındaki cihazlar',
                      style: Theme.of(context).textTheme.titleLarge?.copyWith(
                        fontWeight: FontWeight.w700,
                        color: const Color(0xFFF4F7FC),
                      ),
                    ),
                    Text(
                      '${devices.length} cihaz',
                      style: const TextStyle(color: Color(0xFF778397)),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                if (isScanning) const _ScanningCard(),
                if (isScanning) const SizedBox(height: 12),
                if (!isScanning && discoveryError != null)
                  Card(
                    child: ListTile(
                      leading: const Icon(
                        Icons.error_outline_rounded,
                        color: Color(0xFFFF647C),
                      ),
                      title: Text(discoveryError!),
                      trailing: IconButton(
                        onPressed: _scan,
                        icon: const Icon(Icons.refresh_rounded),
                        tooltip: 'Tekrar tara',
                      ),
                    ),
                  )
                else if (!isScanning &&
                    discoveryError == null &&
                    devices.isEmpty)
                  const _EmptyDevicesCard()
                else if (!isScanning && discoveryError == null)
                  ...devices.map(
                    (device) => Padding(
                      padding: const EdgeInsets.only(bottom: 10),
                      child: _DeviceCard(
                        device: device,
                        selected: selectedDevice == device,
                        onTap: () => _selectDevice(device),
                      ),
                    ),
                  ),
                const SizedBox(height: 16),
                SizedBox(
                  width: double.infinity,
                  height: 54,
                  child: FilledButton.icon(
                    onPressed:
                        selectedDevice == null ||
                            selectedIsPaired ||
                            isScanning ||
                            isPairing
                        ? null
                        : _requestPairing,
                    style: FilledButton.styleFrom(
                      backgroundColor: const Color(0xFF55D9F5),
                      foregroundColor: const Color(0xFF071014),
                      disabledBackgroundColor: const Color(0xFF1B2330),
                      disabledForegroundColor: const Color(0xFF778397),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(16),
                      ),
                    ),
                    icon: isPairing
                        ? const SizedBox(
                            width: 20,
                            height: 20,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Icon(Icons.bolt_rounded),
                    label: Text(
                      isPairing
                          ? 'Güvenli bağlantı kuruluyor...'
                          : selectedIsPaired
                          ? 'Cihaz eşleştirildi'
                          : 'Güvenli bağlantı başlat',
                    ),
                  ),
                ),
                const SizedBox(height: 10),
                SizedBox(
                  width: double.infinity,
                  height: 54,
                  child: OutlinedButton.icon(
                    onPressed: isScanning || isPairing ? null : _scan,
                    style: OutlinedButton.styleFrom(
                      foregroundColor: const Color(0xFF55D9F5),
                      disabledForegroundColor: const Color(0xFF778397),
                      side: const BorderSide(color: Color(0x6655D9F5)),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(16),
                      ),
                    ),
                    icon: isScanning
                        ? const SizedBox(
                            width: 18,
                            height: 18,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Icon(Icons.refresh_rounded),
                    label: Text(
                      isScanning ? 'Cihazlar aranıyor...' : 'Cihazları yenile',
                    ),
                  ),
                ),
                if (selectedIsPaired) ...[
                  const SizedBox(height: 10),
                  SizedBox(
                    width: double.infinity,
                    height: 54,
                    child: FilledButton.icon(
                      onPressed: isSending ? null : _sendFile,
                      style: FilledButton.styleFrom(
                        backgroundColor: const Color(0xFF45D6A0),
                        foregroundColor: const Color(0xFF071014),
                        disabledBackgroundColor: const Color(0xFF1B2330),
                        disabledForegroundColor: const Color(0xFF778397),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(16),
                        ),
                      ),
                      icon: isSending
                          ? const SizedBox(
                              width: 20,
                              height: 20,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : const Icon(Icons.upload_file_rounded),
                      label: Text(
                        isSending ? 'Dosya gönderiliyor...' : 'Dosya gönder',
                      ),
                    ),
                  ),
                  const SizedBox(height: 10),
                  SizedBox(
                    width: double.infinity,
                    height: 54,
                    child: OutlinedButton.icon(
                      onPressed: isSending ? null : _forgetSelectedDevice,
                      style: OutlinedButton.styleFrom(
                        foregroundColor: const Color(0xFFFF647C),
                        disabledForegroundColor: const Color(0xFF778397),
                        side: const BorderSide(color: Color(0x66FF647C)),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(16),
                        ),
                      ),
                      icon: const Icon(Icons.link_off_rounded),
                      label: const Text('Eşleşmeyi kaldır'),
                    ),
                  ),
                ],
                if (transferProgressById.isNotEmpty) ...[
                  const SizedBox(height: 26),
                  _TransferProgressSection(
                    transfers: transferProgressById.values.toList(),
                    onCancel: _cancelTransfer,
                  ),
                ],
              ],
            ),
          ],
        ),
      ),
    );
  }
}

String _formatReadableBytes(BigInt bytes) {
  final value = bytes.toDouble();
  if (value < 1024) return '${bytes.toInt()} B';
  if (value < 1024 * 1024) return '${(value / 1024).toStringAsFixed(1)} KB';
  if (value < 1024 * 1024 * 1024) {
    return '${(value / (1024 * 1024)).toStringAsFixed(1)} MB';
  }
  return '${(value / (1024 * 1024 * 1024)).toStringAsFixed(1)} GB';
}

class _TransferProgressSection extends StatelessWidget {
  const _TransferProgressSection({
    required this.transfers,
    required this.onCancel,
  });

  final List<TransferProgress> transfers;
  final Future<void> Function(TransferProgress transfer) onCancel;

  @override
  Widget build(BuildContext context) {
    final ordered = [...transfers]
      ..sort((a, b) => b.transferId.compareTo(a.transferId));
    final visible = ordered.take(6).toList();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text(
              'Aktarımlar',
              style: Theme.of(context).textTheme.titleLarge?.copyWith(
                fontWeight: FontWeight.w700,
                color: const Color(0xFFF4F7FC),
              ),
            ),
            const Icon(Icons.swap_vert_rounded, color: Color(0xFF8B7CFF)),
          ],
        ),
        const SizedBox(height: 12),
        ...visible.map(
          (transfer) => Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: _TransferProgressCard(
              transfer: transfer,
              onCancel: onCancel,
            ),
          ),
        ),
      ],
    );
  }
}

class _TransferProgressCard extends StatelessWidget {
  const _TransferProgressCard({required this.transfer, required this.onCancel});

  final TransferProgress transfer;
  final Future<void> Function(TransferProgress transfer) onCancel;

  bool get isSending => transfer.direction == 'sent';
  bool get isActive => transfer.state == 'active';
  bool get isFailed => transfer.state == 'failed';
  bool get isCompleted => transfer.state == 'completed';
  bool get isCancelled => transfer.state == 'cancelled';

  Color get accent {
    if (isFailed) return const Color(0xFFFF647C);
    if (isCancelled) return const Color(0xFFFFB454);
    if (isCompleted) return const Color(0xFF45D6A0);
    return isSending ? const Color(0xFF55D9F5) : const Color(0xFF8B7CFF);
  }

  String get status {
    if (isFailed) return 'Aktarım başarısız';
    if (isCancelled) return 'İptal edildi';
    if (isCompleted) return 'Tamamlandı';
    return isSending ? 'Gönderiliyor...' : 'Alınıyor...';
  }

  @override
  Widget build(BuildContext context) {
    final total = transfer.totalBytes.toDouble();
    final completed = transfer.transferredBytes.toDouble();
    final ratio = total == 0
        ? (isCompleted ? 1.0 : 0.0)
        : (completed / total).clamp(0.0, 1.0).toDouble();
    final percent = (ratio * 100).round();

    return Card(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(15, 14, 15, 13),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Container(
                  width: 40,
                  height: 40,
                  decoration: BoxDecoration(
                    color: accent.withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(13),
                  ),
                  child: Icon(
                    isSending
                        ? Icons.arrow_upward_rounded
                        : Icons.arrow_downward_rounded,
                    color: accent,
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        transfer.fileName,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontWeight: FontWeight.w600),
                      ),
                      const SizedBox(height: 3),
                      Text(
                        isSending ? 'Gönderilen' : 'Alınan',
                        style: TextStyle(color: accent, fontSize: 12),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 10),
                Text(
                  '$percent%',
                  style: TextStyle(color: accent, fontWeight: FontWeight.w700),
                ),
              ],
            ),
            const SizedBox(height: 13),
            TweenAnimationBuilder<double>(
              tween: Tween(begin: 0, end: ratio),
              duration: const Duration(milliseconds: 260),
              curve: Curves.easeOutCubic,
              builder: (context, value, child) => ClipRRect(
                borderRadius: BorderRadius.circular(10),
                child: LinearProgressIndicator(
                  value: value,
                  minHeight: 7,
                  backgroundColor: const Color(0xFF252D3A),
                  valueColor: AlwaysStoppedAnimation<Color>(accent),
                ),
              ),
            ),
            const SizedBox(height: 8),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text(
                  '${_formatReadableBytes(transfer.transferredBytes)} / ${_formatReadableBytes(transfer.totalBytes)}',
                  style: const TextStyle(
                    color: Color(0xFF8C98AA),
                    fontSize: 12,
                  ),
                ),
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (isActive) ...[
                      SizedBox(
                        width: 11,
                        height: 11,
                        child: CircularProgressIndicator(
                          strokeWidth: 1.7,
                          color: accent,
                        ),
                      ),
                      const SizedBox(width: 6),
                    ],
                    Text(status, style: TextStyle(color: accent, fontSize: 12)),
                    if (isActive) ...[
                      const SizedBox(width: 8),
                      IconButton(
                        onPressed: () => onCancel(transfer),
                        icon: const Icon(Icons.stop_circle_outlined),
                        tooltip: 'Aktarımı iptal et',
                        visualDensity: VisualDensity.compact,
                        padding: EdgeInsets.zero,
                        constraints: const BoxConstraints(
                          minWidth: 30,
                          minHeight: 30,
                        ),
                      ),
                    ],
                  ],
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _Wordmark extends StatelessWidget {
  const _Wordmark();

  @override
  Widget build(BuildContext context) {
    return const Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        ClipRRect(
          borderRadius: BorderRadius.all(Radius.circular(9)),
          child: SizedBox(
            width: 38,
            height: 32,
            child: Image(
              image: AssetImage('assets/branding/portS-logo-transparent.png'),
              fit: BoxFit.cover,
              alignment: Alignment.center,
            ),
          ),
        ),
        SizedBox(width: 9),
        Text(
          'portS',
          style: TextStyle(
            color: Color(0xFFF4F7FC),
            fontSize: 21,
            fontWeight: FontWeight.w700,
            letterSpacing: 0.2,
          ),
        ),
      ],
    );
  }
}

class _StatusPill extends StatelessWidget {
  const _StatusPill({required this.ready, required this.label});

  final bool ready;
  final String label;

  @override
  Widget build(BuildContext context) {
    final color = ready ? const Color(0xFF45D6A0) : const Color(0xFFFF647C);
    return DecoratedBox(
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.10),
        borderRadius: BorderRadius.circular(30),
        border: Border.all(color: color.withValues(alpha: 0.24)),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 7,
              height: 7,
              decoration: BoxDecoration(color: color, shape: BoxShape.circle),
            ),
            const SizedBox(width: 8),
            Flexible(
              child: Text(
                label,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(color: color, fontSize: 12),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _ConnectionHero extends StatelessWidget {
  const _ConnectionHero({
    required this.animation,
    required this.state,
    required this.deviceCount,
  });

  final Animation<double> animation;
  final ConnectionVisualState state;
  final int deviceCount;

  bool get isScanning => state == ConnectionVisualState.scanning;

  Color get accent => _connectionAccent(state);
  Color get secondary => _connectionSecondary(state);

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: 190,
      height: 190,
      child: AnimatedBuilder(
        animation: animation,
        builder: (context, child) {
          final pulse = isScanning ? (animation.value * 2 - 1).abs() : 0.0;
          return Stack(
            alignment: Alignment.center,
            children: [
              if (isScanning)
                Container(
                  width: 108 + pulse * 36,
                  height: 108 + pulse * 36,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    border: Border.all(
                      color: accent.withValues(alpha: 0.28 - pulse * 0.16),
                      width: 1.5,
                    ),
                  ),
                ),
              AnimatedContainer(
                duration: const Duration(milliseconds: 560),
                curve: Curves.easeInOutCubic,
                width: 92,
                height: 92,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: const Color(0xFF0D1428),
                  border: Border.all(color: accent.withValues(alpha: 0.65)),
                  boxShadow: [
                    BoxShadow(
                      color: accent.withValues(alpha: 0.16),
                      blurRadius: 28,
                      spreadRadius: 4,
                    ),
                  ],
                ),
                child: TweenAnimationBuilder<Color?>(
                  tween: ColorTween(end: accent),
                  duration: const Duration(milliseconds: 560),
                  curve: Curves.easeInOutCubic,
                  builder: (context, color, child) => Icon(
                    state == ConnectionVisualState.connected
                        ? Icons.check_rounded
                        : state == ConnectionVisualState.rejected
                        ? Icons.close_rounded
                        : state == ConnectionVisualState.connecting
                        ? Icons.link_rounded
                        : isScanning
                        ? Icons.radar_rounded
                        : deviceCount > 0
                        ? Icons.hub_rounded
                        : Icons.wifi_find_rounded,
                    size: 38,
                    color: color,
                  ),
                ),
              ),
              Positioned(
                top: 13,
                right: 22,
                child: _ConnectionDot(
                  color: secondary,
                  offset: isScanning ? animation.value * 10 : 0,
                ),
              ),
              Positioned(
                bottom: 19,
                left: 17,
                child: _ConnectionDot(
                  color: accent,
                  offset: isScanning ? -animation.value * 8 : 0,
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}

class _AmbientNetworkBackground extends StatelessWidget {
  const _AmbientNetworkBackground({
    super.key,
    required this.animation,
    required this.state,
  });

  final Animation<double> animation;
  final ConnectionVisualState state;

  @override
  Widget build(BuildContext context) {
    return CustomPaint(
      painter: _AmbientNetworkPainter(animation, state),
      child: const SizedBox.expand(),
    );
  }
}

class _AmbientNetworkPainter extends CustomPainter {
  const _AmbientNetworkPainter(this.animation, this.state)
    : super(repaint: animation);

  final Animation<double> animation;
  final ConnectionVisualState state;

  @override
  void paint(Canvas canvas, Size size) {
    final phase = animation.value * math.pi * 2;
    final primary = _connectionAccent(state);
    final secondary = _connectionSecondary(state);
    final isRejected = state == ConnectionVisualState.rejected;
    final glows = [
      (
        Offset(
          size.width * (0.18 + math.sin(phase) * 0.08),
          size.height * 0.18,
        ),
        primary.withValues(alpha: isRejected ? 0.22 : 0.16),
        280.0,
      ),
      (
        Offset(
          size.width * (0.82 + math.cos(phase * 0.8) * 0.08),
          size.height * 0.42,
        ),
        secondary.withValues(alpha: isRejected ? 0.18 : 0.13),
        330.0,
      ),
      (
        Offset(
          size.width * 0.42,
          size.height * (0.80 + math.sin(phase * 0.6) * 0.05),
        ),
        primary.withValues(alpha: 0.12),
        260.0,
      ),
    ];
    for (final (center, color, radius) in glows) {
      final paint = Paint()
        ..shader = RadialGradient(colors: [color, color.withValues(alpha: 0)])
            .createShader(Rect.fromCircle(center: center, radius: radius));
      canvas.drawCircle(center, radius, paint);
    }

    final flowColors = [
      primary.withValues(alpha: 0.22),
      secondary.withValues(alpha: 0.18),
    ];
    for (var index = 0; index < 5; index++) {
      final path = Path()
        ..moveTo(-40, size.height * (0.12 + index * 0.19))
        ..cubicTo(
          size.width * 0.28,
          size.height * (0.02 + index * 0.19),
          size.width * 0.62,
          size.height * (0.28 + index * 0.16),
          size.width + 40,
          size.height * (0.12 + index * 0.17),
        );
      canvas.drawPath(
        path,
        Paint()
          ..color = flowColors[index.isEven ? 0 : 1]
          ..style = PaintingStyle.stroke
          ..strokeWidth = index == 2 ? 1.5 : 0.8,
      );

      for (var particle = 0; particle < 3; particle++) {
        final progress = (animation.value + particle * 0.31 + index * 0.09) % 1;
        final x = size.width * progress;
        final y =
            size.height *
            (0.12 +
                index * 0.17 +
                math.sin(progress * math.pi * 2 + index) * 0.07);
        final dot = Paint()
          ..color = flowColors[index.isEven ? 0 : 1].withValues(alpha: 0.62);
        canvas.drawCircle(Offset(x, y), index == 2 ? 2.5 : 1.6, dot);
      }
    }

    final gridDot = Paint();
    for (var index = 0; index < 26; index++) {
      final x = size.width * ((index * 0.173 + 0.04) % 0.94);
      final y = size.height * ((index * 0.097 + 0.08) % 0.86);
      gridDot.color = (index.isEven ? primary : secondary).withValues(
        alpha: 0.08 + (math.sin(phase + index) + 1) * 0.025,
      );
      canvas.drawCircle(Offset(x, y), index % 4 == 0 ? 2 : 1, gridDot);
    }
  }

  @override
  bool shouldRepaint(covariant _AmbientNetworkPainter oldDelegate) =>
      oldDelegate.state != state;
}

class _ConnectionDot extends StatelessWidget {
  const _ConnectionDot({required this.color, required this.offset});

  final Color color;
  final double offset;

  @override
  Widget build(BuildContext context) {
    return Transform.translate(
      offset: Offset(offset, -offset * 0.35),
      child: Container(
        width: 9,
        height: 9,
        decoration: BoxDecoration(
          color: color,
          shape: BoxShape.circle,
          boxShadow: [
            BoxShadow(color: color.withValues(alpha: 0.6), blurRadius: 10),
          ],
        ),
      ),
    );
  }
}

class _ScanningCard extends StatelessWidget {
  const _ScanningCard();

  @override
  Widget build(BuildContext context) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Row(
          children: [
            const SizedBox(
              width: 22,
              height: 22,
              child: CircularProgressIndicator(
                strokeWidth: 2.4,
                color: Color(0xFFEAF8FF),
              ),
            ),
            const SizedBox(width: 14),
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Yakındaki cihazlar aranıyor...',
                  style: Theme.of(context).textTheme.titleSmall,
                ),
                const SizedBox(height: 3),
                const Text(
                  'Aşağı çekerek yeniden tarayabilirsin.',
                  style: TextStyle(color: Color(0xFF8C98AA), fontSize: 12),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _EmptyDevicesCard extends StatelessWidget {
  const _EmptyDevicesCard();

  @override
  Widget build(BuildContext context) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 22),
        child: Row(
          children: [
            Container(
              width: 48,
              height: 48,
              decoration: BoxDecoration(
                color: const Color(0xFF1B2330),
                borderRadius: BorderRadius.circular(15),
              ),
              child: const Icon(
                Icons.devices_other_rounded,
                color: Color(0xFF778397),
              ),
            ),
            const SizedBox(width: 14),
            const Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('Henüz cihaz yok'),
                  SizedBox(height: 4),
                  Text(
                    'Aynı Wi‑Fi ağında portS açık mı?',
                    style: TextStyle(color: Color(0xFF8C98AA), fontSize: 12),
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

class _DeviceCard extends StatelessWidget {
  const _DeviceCard({
    required this.device,
    required this.selected,
    required this.onTap,
  });

  final Device device;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final accent = selected ? const Color(0xFF55D9F5) : const Color(0xFF778397);
    return Card(
      color: selected ? const Color(0xFF182B35) : null,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(18),
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Row(
            children: [
              Container(
                width: 48,
                height: 48,
                decoration: BoxDecoration(
                  color: selected
                      ? const Color(0x2255D9F5)
                      : const Color(0xFF1B2330),
                  borderRadius: BorderRadius.circular(15),
                ),
                child: Icon(
                  device.platform.toLowerCase().contains('android')
                      ? Icons.phone_android_rounded
                      : device.platform.toLowerCase().contains('linux')
                      ? Icons.computer_rounded
                      : Icons.devices_other_rounded,
                  color: accent,
                ),
              ),
              const SizedBox(width: 13),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      device.name,
                      style: const TextStyle(fontWeight: FontWeight.w600),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      '${device.platform}  ·  ${device.address}:${device.port}',
                      style: const TextStyle(
                        color: Color(0xFF8C98AA),
                        fontSize: 12,
                      ),
                    ),
                  ],
                ),
              ),
              Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Text(
                    device.isPaired ? 'Bağlı' : 'Bağlı değil',
                    style: TextStyle(
                      color: device.isPaired
                          ? const Color(0xFF45D6A0)
                          : const Color(0xFF8C98AA),
                      fontSize: 11,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(height: 8),
                  AnimatedContainer(
                    duration: const Duration(milliseconds: 220),
                    width: 24,
                    height: 24,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      border: Border.all(
                        color: accent,
                        width: selected ? 7 : 2,
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
