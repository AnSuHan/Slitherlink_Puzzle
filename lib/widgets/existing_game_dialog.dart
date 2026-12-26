import 'package:flutter/material.dart';

import '../l10n/app_localizations.dart';

/// What the player picked when a new game would replace one already in progress.
enum ExistingGameChoice { resume, startNew }

/// Asks before "New game" replaces the saved game with the same shape, size and
/// difficulty (both are stored under one key, so starting new overwrites it).
///
/// Returns null when the dialog is dismissed or cancelled.
Future<ExistingGameChoice?> askExistingGame(
  BuildContext context,
  AppLocalizations loc, {
  required bool isDark,
  Color? primary,
}) {
  return showDialog<ExistingGameChoice>(
    context: context,
    builder: (ctx) {
      return Dialog(
        backgroundColor: isDark ? const Color(0xFF1E1E3A) : Colors.white,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.history_rounded, size: 56, color: primary ?? const Color(0xFF5C6BC0)),
              const SizedBox(height: 16),
              Text(
                loc.translate('existing_game_title'),
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 20,
                  fontWeight: FontWeight.w700,
                  color: isDark ? Colors.white : Colors.black87,
                ),
              ),
              const SizedBox(height: 12),
              Text(
                loc.translate('existing_game_body'),
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 14, color: isDark ? Colors.white70 : Colors.black54),
              ),
              const SizedBox(height: 24),
              SizedBox(
                width: double.infinity,
                child: ElevatedButton(
                  key: const Key('existing_game_resume'),
                  onPressed: () => Navigator.of(ctx).pop(ExistingGameChoice.resume),
                  child: Text(loc.translate('existing_game_resume')),
                ),
              ),
              const SizedBox(height: 8),
              SizedBox(
                width: double.infinity,
                child: OutlinedButton(
                  key: const Key('existing_game_new'),
                  onPressed: () => Navigator.of(ctx).pop(ExistingGameChoice.startNew),
                  child: Text(loc.translate('existing_game_new')),
                ),
              ),
              const SizedBox(height: 4),
              SizedBox(
                width: double.infinity,
                child: TextButton(
                  key: const Key('existing_game_cancel'),
                  onPressed: () => Navigator.of(ctx).pop(),
                  child: Text(loc.translate('btn_cancel')),
                ),
              ),
            ],
          ),
        ),
      );
    },
  );
}
