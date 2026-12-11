import 'package:flutter/material.dart';
import 'package:nexo/core/config.dart';
import 'package:nexo/core/design/theme.dart';
import 'package:nexo/platform/updates/update_service.dart';
import 'package:nexo/l10n/app_localizations.dart';
import 'package:nexo/core/design/tokens.dart';

class UpdateBanner extends StatefulWidget {
  const UpdateBanner({super.key});
  @override
  State<UpdateBanner> createState() => _UpdateBannerState();
}

class _UpdateBannerState extends State<UpdateBanner> {
  bool _dismissed = false;
  @override
  Widget build(BuildContext context) {
    // En la Store, las actualizaciones las gestiona Windows: sin banner propio.
    if (StoreBuild.isStore) return const SizedBox.shrink();
    final updater = UpdateService.instance;
    if (updater == null || !updater.isSupported) {
      return const SizedBox.shrink();
    }
    return ListenableBuilder(
      listenable: updater,
      builder: (context, _) {
        final l = AppLocalizations.of(context);
        final status = updater.currentStatus();
        final visible =
            status.state == UpdateState.available ||
            status.state == UpdateState.ready;
        // Una actualización obligatoria no se puede cerrar.
        if (!visible || (_dismissed && !status.required)) {
          return const SizedBox.shrink();
        }
        final ready = status.state == UpdateState.ready;
        final version = status.latestVersion ?? '';
        return Material(
          color: NexoTheme.primary.withValues(alpha: AppOpacity.tint),
          child: InkWell(
            onTap: updater.isBusy ? null : () => updater.installDownloaded(),
            child: Padding(
              padding: const EdgeInsets.symmetric(
                horizontal: AppSpacing.cozy,
                vertical: AppSpacing.snug,
              ),
              child: Row(
                children: [
                  Icon(
                    Icons.system_update_alt_rounded,
                    size: AppIcon.lg,
                    color: NexoTheme.primary,
                  ),
                  const SizedBox(width: AppSpacing.snug),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          status.required
                              ? l.updBannerRequiredTitle
                              : ready
                              ? l.updBannerReadyTitle
                              : l.updBannerAvailableTitle,
                          style: TextStyle(
                            fontSize: AppFont.label,
                            fontWeight: FontWeight.w700,
                            color: NexoTheme.textPrimary,
                          ),
                        ),
                        Text(
                          status.required
                              ? l.updBannerRequiredBody(version)
                              : ready
                              ? l.updBannerReadyBody(version)
                              : l.updBannerAvailableBody(version),
                          style: TextStyle(
                            fontSize: AppFont.caption,
                            color: NexoTheme.textSecondary,
                          ),
                        ),
                      ],
                    ),
                  ),
                  if (updater.isBusy)
                    const SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  else if (!status.required)
                    IconButton(
                      icon: Icon(
                        Icons.close_rounded,
                        size: AppIcon.md,
                        color: NexoTheme.textMuted,
                      ),
                      visualDensity: VisualDensity.compact,
                      tooltip: l.updDismiss,
                      onPressed: () => setState(() => _dismissed = true),
                    ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}
