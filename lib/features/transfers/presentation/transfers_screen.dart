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
        description: 'Keep both apps visible while sending or receiving. Retrying starts the download again.',
        children: [
          if (controller == null || controller.sessions.isEmpty)
            EmptyState(
              icon: Icons.swap_horiz,
              title: 'No transfers yet',
              description: controller == null
                  ? 'File transfers require Windows x64 or Android 10 or later with supported local storage.'
                  : 'Search another device and choose Download beside a file. You decide where to save the copy.',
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
                        Semantics(
                          container: true,
                          child: LinearProgressIndicator(
                            semanticsLabel: s.incoming
                                ? 'Download progress'
                                : 'Send progress',
                            value:
                                s.phase == TransferPhase.transferring &&
                                    s.total > 0
                                ? s.bytes / s.total
                                : null,
                          ),
                        ),
                      ],
                      const SizedBox(height: 8),
                      Text(
                        [
                          if (s.phase == TransferPhase.transferring &&
                              s.total > 0)
                            '${(100 * s.bytes / s.total).floor()}%',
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

  String _status(TransferSession s) =>
      s.active && s.failure == TransferFailure.cancelled
      ? 'Cancelling… Close any open folder picker to finish.'
      : switch (s.phase) {
          TransferPhase.selecting => 'Choose a destination',
          TransferPhase.connecting => 'Connecting and checking access…',
          TransferPhase.authorizing => 'Checking access…',
          TransferPhase.transferring => s.incoming ? 'Downloading' : 'Sending',
          TransferPhase.verifying => 'Checking the downloaded file…',
          TransferPhase.saving => 'Saving verified copy…',
          TransferPhase.completed => 'Completed · Verified and saved',
          TransferPhase.sent =>
            'Sent · Check the other device to confirm it was saved',
          TransferPhase.cancelled => 'Cancelled',
          TransferPhase.interrupted when s.failure == TransferFailure.timeout =>
            'Timed out · Check both devices and search again.',
          TransferPhase.interrupted
              when s.failure == TransferFailure.shutdown =>
            'Networking stopped · Reconnect both devices and search again.',
          TransferPhase.interrupted =>
            'Interrupted · Check networking and access, then search again.',
          TransferPhase.failed => switch (s.error) {
            FileFailure.unavailable =>
              'Unavailable · Check sharing and refresh the search.',
            FileFailure.busy =>
              'Busy · Try again when the other operation finishes.',
            FileFailure.integrity || FileFailure.framing => 'File check failed · No verified copy saved. Search again and retry.',
            _ =>
              s.incoming
                  ? 'Save failed · Check for a partial file and free space, then choose another folder.'
                  : 'Source unavailable · Check access and refresh My folders.',
          },
        };
}
