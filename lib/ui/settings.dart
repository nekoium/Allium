import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';

import '../controller.dart';
import '../core/model.dart';
import 'theme.dart';

class SettingsPage extends StatelessWidget {
  const SettingsPage({super.key, required this.controller});
  final AppController controller;
  Future<void> _addPeer(BuildContext context) async {
    final address = TextEditingController(), key = TextEditingController();
    String? error;
    final peer = await showDialog<Peer>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setState) => AlertDialog(
          title: const Text('Peer'),
          content: SizedBox(
            width: 300,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextField(
                  controller: address,
                  autofocus: true,
                  autocorrect: false,
                  decoration: const InputDecoration(labelText: 'Address'),
                  keyboardType: TextInputType.url,
                ),
                TextField(
                  controller: key,
                  autocorrect: false,
                  decoration: InputDecoration(
                    labelText: 'Key',
                    errorText: error,
                  ),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Cancel'),
            ),
            TextButton(
              onPressed: () {
                try {
                  Navigator.pop(
                    context,
                    Peer(address.text.trim(), key.text.trim()),
                  );
                } catch (_) {
                  setState(() => error = 'Invalid peer');
                }
              },
              child: const Text('Add'),
            ),
          ],
        ),
      ),
    );
    // Dialog route transitions may still reference controllers for one frame.
    await Future<void>.delayed(const Duration(milliseconds: 250));
    address.dispose();
    key.dispose();
    if (peer != null) {
      await controller.run(() async {
        if (controller.store.config.peers.length >= 64) {
          throw const FormatException('Too many peers');
        }
        controller.store.config.peers.add(peer);
        await controller.store.saveConfig();
      });
    }
  }

  Widget _label(String text, [Widget? action]) => Padding(
    padding: const EdgeInsets.fromLTRB(4, 0, 4, 6),
    child: Row(
      children: [
        Text(
          text,
          style: const TextStyle(
            fontSize: 12,
            fontWeight: FontWeight.w500,
            color: plum,
          ),
        ),
        const Spacer(),
        ?action,
      ],
    ),
  );
  @override
  Widget build(BuildContext context) {
    final config = controller.store.config;
    final lan = config.mode == 'lan';
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
      children: [
        _label('Sync'),
        SizedBox(
          width: double.infinity,
          child: SegmentedButton<String>(
            style: const ButtonStyle(visualDensity: VisualDensity.compact),
            segments: const [
              ButtonSegment(
                value: 'lan',
                label: Text('LAN / Tailscale', style: TextStyle(fontSize: 13)),
              ),
              ButtonSegment(
                value: 'syncthing',
                label: Text('Syncthing', style: TextStyle(fontSize: 13)),
              ),
            ],
            selected: {config.mode},
            onSelectionChanged: (selected) {
              config.mode = selected.single;
              unawaited(controller.run(controller.configureSync));
            },
          ),
        ),
        const SizedBox(height: 20),
        if (lan) ...[
          _label(
            'Peers',
            SizedBox(
              height: 28,
              width: 28,
              child: IconButton(
                padding: EdgeInsets.zero,
                tooltip: 'Add peer',
                onPressed: () => _addPeer(context),
                icon: const Icon(Icons.add, color: plum, size: 20),
              ),
            ),
          ),
          for (final peer in config.peers)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Container(
                decoration: BoxDecoration(
                  border: Border.all(color: const Color(0xFF968BA3)),
                  borderRadius: BorderRadius.circular(12),
                ),
                padding: const EdgeInsets.fromLTRB(14, 4, 4, 4),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        peer.address.replaceFirst(RegExp(r'^https?://'), ''),
                        style: const TextStyle(fontSize: 14),
                      ),
                    ),
                    IconButton(
                      tooltip: 'Remove peer',
                      onPressed: () {
                        config.peers.remove(peer);
                        unawaited(controller.run(controller.store.saveConfig));
                      },
                      icon: const Icon(Icons.close, size: 19),
                    ),
                  ],
                ),
              ),
            ),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: TextFormField(
                  initialValue: '${config.port}',
                  keyboardType: TextInputType.number,
                  decoration: const InputDecoration(labelText: 'Port'),
                  onFieldSubmitted: (value) {
                    final port = int.tryParse(value);
                    if (port == null || port < 1 || port > 65535) return;
                    config.port = port;
                    unawaited(controller.run(controller.configureSync));
                  },
                ),
              ),
              const SizedBox(width: 16),
              TextButton.icon(
                onPressed: () =>
                    Clipboard.setData(ClipboardData(text: config.key)),
                icon: const Icon(Icons.content_copy, size: 18),
                label: const Text('Key'),
              ),
            ],
          ),
        ] else ...[
          _label('Folder'),
          InkWell(
            borderRadius: BorderRadius.circular(12),
            onTap: () => controller.run(() async {
              final folder = await controller.platform.selectFolder();
              if (folder != null) {
                config.folder = folder;
                await controller.store.saveConfig();
              }
            }),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
              decoration: BoxDecoration(
                border: Border.all(color: const Color(0xFF968BA3)),
                borderRadius: BorderRadius.circular(12),
              ),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      config.folder ?? '',
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 14),
                    ),
                  ),
                  const Icon(Icons.folder_open, size: 22),
                ],
              ),
            ),
          ),
        ],
        const SizedBox(height: 20),
        Row(
          children: [
            const Expanded(
              child: Padding(
                padding: EdgeInsets.only(left: 4),
                child: Text('Notifications'),
              ),
            ),
            Switch(
              value: config.notifications,
              onChanged: (value) {
                config.notifications = value;
                unawaited(
                  controller.run(() async {
                    await controller.store.saveConfig();
                    if (value) await controller.platform.requestNotifications();
                  }),
                );
              },
            ),
          ],
        ),
      ],
    );
  }
}
