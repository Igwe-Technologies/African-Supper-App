import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../../core/network/api_client.dart';
import '../../../core/theme/app_theme.dart';
import '../../auth/data/auth_provider.dart';
import '../../../shared/models/device_session.dart';

/// US-2.4: list this user's active device sessions and let them revoke
/// any of them (e.g. "log out of a lost phone" from a trusted device).
class DeviceSessionsScreen extends StatefulWidget {
  const DeviceSessionsScreen({super.key});

  @override
  State<DeviceSessionsScreen> createState() => _DeviceSessionsScreenState();
}

class _DeviceSessionsScreenState extends State<DeviceSessionsScreen> {
  List<DeviceSession>? _devices;
  String? _errorMessage;
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _errorMessage = null;
    });
    final auth = context.read<AuthProvider>();
    try {
      final currentDeviceId = await auth.deviceId;
      final devices = await auth.repository.listDevices(currentDeviceId: currentDeviceId);
      setState(() {
        _devices = devices;
        _loading = false;
      });
    } on ApiException catch (e) {
      setState(() {
        _errorMessage = e.message;
        _loading = false;
      });
    }
  }

  Future<void> _revoke(DeviceSession device) async {
    final auth = context.read<AuthProvider>();
    try {
      await auth.repository.revokeDevice(deviceId: device.id);
      if (device.isCurrent) {
        // Revoking the current device's own session should behave the
        // same as logging out locally.
        await auth.logout();
        return;
      }
      await _load();
    } on ApiException catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.message)));
      }
    }
  }

  IconData _platformIcon(String platform) {
    switch (platform) {
      case 'android':
        return Icons.phone_android;
      case 'ios':
        return Icons.phone_iphone;
      default:
        return Icons.computer;
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Active sessions')),
      body: SafeArea(
        child: _loading
            ? const Center(child: CircularProgressIndicator())
            : _errorMessage != null
                ? Center(
                    child: Padding(
                      padding: const EdgeInsets.all(24),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(_errorMessage!, textAlign: TextAlign.center),
                          const SizedBox(height: 12),
                          ElevatedButton(onPressed: _load, child: const Text('Retry')),
                        ],
                      ),
                    ),
                  )
                : (_devices == null || _devices!.isEmpty)
                    ? const Center(child: Text('No active sessions found.'))
                    : RefreshIndicator(
                        onRefresh: _load,
                        child: ListView.separated(
                          padding: const EdgeInsets.all(16),
                          itemCount: _devices!.length,
                          separatorBuilder: (_, __) => const SizedBox(height: 8),
                          itemBuilder: (context, index) {
                            final device = _devices![index];
                            return Card(
                              child: ListTile(
                                leading: Icon(_platformIcon(device.platform), color: AppColors.primary),
                                title: Text(
                                  device.deviceName.isNotEmpty ? device.deviceName : device.platform,
                                ),
                                subtitle: Text(
                                  device.isCurrent
                                      ? 'This device'
                                      : (device.lastSeenAt != null
                                          ? 'Last seen ${device.lastSeenAt}'
                                          : 'Session active'),
                                ),
                                trailing: TextButton(
                                  onPressed: () => _revoke(device),
                                  style: TextButton.styleFrom(foregroundColor: AppColors.danger),
                                  child: Text(device.isCurrent ? 'Log out' : 'Revoke'),
                                ),
                              ),
                            );
                          },
                        ),
                      ),
      ),
    );
  }
}
