import 'package:material_ui/material_ui.dart';

import '../../../core/networking/protocol/retrieval.dart';
import '../../../core/widgets/empty_state.dart';
import '../../../core/widgets/feature_page.dart';
import '../../../core/widgets/local_metadata.dart';
import '../application/transfer_coordinator.dart';

class TransfersScreen extends StatelessWidget {
  const TransfersScreen({super.key, this.transfers});
  final TransferCoordinator? transfers;

  @override
  Widget build(BuildContext context) {
    final controller = transfers;
    return ListenableBuilder(
      listenable: Listenable.merge([controller]),
      builder: (context, _) => FeaturePage(
        title: 'Transfers',
        description: 'Track files you retrieve from paired devices.',
        children: [
          if (controller == null || controller.sessions.isEmpty)
            const EmptyState(
              icon: Icons.swap_horiz,
              title: 'No transfers yet',
              description: 'Choose Download on a shared search result to save a copy here.',
            )
          else
            for (final s in controller.sessions)
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Text(
                        s.name,
                        style: Theme.of(context).textTheme.titleMedium,
                      ),
                      Text(
                        s.incoming
                            ? 'From ${s.device}'
                            : 'This device to ${s.device}',
                      ),
                      const SizedBox(height: 12),
                      Semantics(liveRegion: true, child: Text(_status(s))),
                      if (s.active) ...[
                        const SizedBox(height: 8),
                        LinearProgressIndicator(
                          value:
                              s.phase == TransferPhase.transferring &&
                                  s.total > 0
                              ? s.bytes / s.total
                              : null,
                        ),
                      ],
                      const SizedBox(height: 8),
                      Text(
                        [
                          '${fileSize(s.bytes)} of ${fileSize(s.total)}',
                          '${s.elapsed.inSeconds} s',
                          if (s.elapsed.inSeconds > 0 && s.bytes > 0)
                            '${fileSize((s.bytes * 1000 / s.elapsed.inMilliseconds).round())}/s average',
                        ].join(' · '),
                      ),
                      if (s.cleanupUnconfirmed)
                        Text(
                          s.incoming && s.phase != TransferPhase.completed
                              ? 'Cleanup unconfirmed. Check the destination for partial files.'
                              : 'Storage cleanup unconfirmed.',
                        ),
                      if (s.cancellable)
                        Align(
                          alignment: Alignment.centerLeft,
                          child: TextButton(
                            onPressed: () => controller.cancel(s),
                            child: const Text('Cancel'),
                          ),
                        )
                      else if (!s.active &&
                          s.incoming &&
                          s.phase != TransferPhase.completed)
                        Align(
                          alignment: Alignment.centerLeft,
                          child: TextButton(
                            onPressed: controller.busy
                                ? null
                                : () => controller.download(s.result!),
                            child: const Text('Retry download'),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
        ],
      ),
    );
  }

  String _status(TransferSession s) => switch (s.phase) {
    TransferPhase.selecting => 'Choose a destination',
    TransferPhase.connecting => 'Connecting and checking access…',
    TransferPhase.authorizing => 'Checking access…',
    TransferPhase.transferring => s.incoming ? 'Downloading' : 'Sending',
    TransferPhase.verifying => 'Verifying file integrity…',
    TransferPhase.saving => 'Saving verified copy…',
    TransferPhase.completed => 'Completed · Verified and saved',
    TransferPhase.sent => 'Sent · Remote save unconfirmed',
    TransferPhase.cancelled => 'Cancelled',
    TransferPhase.interrupted =>
      'Interrupted · Check networking and access, then search again.',
    TransferPhase.failed => switch (s.error) {
      FileFailure.unavailable =>
        'Unavailable · Check sharing and refresh the search.',
      FileFailure.busy => 'Busy · Try again when the other operation finishes.',
      FileFailure.integrity ||
      FileFailure.framing => 'Verification failed · No copy published.',
      _ =>
        s.incoming
            ? 'Save failed · Check free space and choose a fresh destination. Check for partial output.'
            : 'Source unavailable · Check access and refresh the index.',
    },
  };
}
