import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:qr_flutter/qr_flutter.dart';
import '../data/person_wikipedia.dart';
import '../data/tmdb_cast_service.dart';

Future<void> showCastWikipedia(BuildContext context, MovieCredit credit) async {
  if (ModalRoute.of(context)?.isCurrent != true) return;
  final focus = FocusManager.instance.primaryFocus;
  final result = PersonWikipedia.instance.forCredit(credit);
  await showDialog<void>(
    context: context,
    builder: (context) => Focus(
      onKeyEvent: (_, event) {
        if (event is KeyDownEvent &&
            (event.logicalKey == LogicalKeyboardKey.goBack ||
                event.logicalKey == LogicalKeyboardKey.escape)) {
          Navigator.pop(context);
          return KeyEventResult.handled;
        }
        return KeyEventResult.ignored;
      },
      child: AlertDialog(
        title: Text(credit.name),
        content: SizedBox(
          width: 280,
          child: FutureBuilder<Uri?>(
            future: result,
            builder: (_, snapshot) {
              if (snapshot.connectionState != ConnectionState.done) {
                return const SizedBox(
                  height: 48,
                  child: Center(child: CircularProgressIndicator()),
                );
              }
              if (snapshot.hasError) {
                return const Text(
                  'Wikipedia could not be reached. Please try again.',
                );
              }
              final uri = snapshot.data;
              if (uri == null) return const Text('Wikipedia page unavailable.');
              return SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      uri.path == '/wiki/Special:Search'
                          ? 'Scan to find ${credit.name} on Wikipedia.'
                          : 'Scan to open Wikipedia on your phone.',
                    ),
                    const SizedBox(height: 16),
                    QrImageView(
                      data: uri.toString(),
                      size: 240,
                      backgroundColor: Colors.white,
                    ),
                  ],
                ),
              );
            },
          ),
        ),
        actions: [
          TextButton(
            autofocus: true,
            onPressed: () => Navigator.pop(context),
            child: const Text('Close'),
          ),
        ],
      ),
    ),
  );
  if (context.mounted && focus?.context != null) focus!.requestFocus();
}
