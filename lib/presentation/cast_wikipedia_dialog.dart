import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:qr_flutter/qr_flutter.dart';
import '../data/person_wikipedia.dart';
import '../data/tmdb_cast_service.dart';

Future<void> showCastWikipedia(
  BuildContext context,
  MovieCredit credit, {
  bool phone = false,
}) async {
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
      child: phone
          ? _PhoneWikipediaDialog(name: credit.name, result: result)
          : AlertDialog(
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
                    if (uri == null)
                      return const Text('Wikipedia page unavailable.');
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

class _PhoneWikipediaDialog extends StatelessWidget {
  final String name;
  final Future<Uri?> result;
  const _PhoneWikipediaDialog({required this.name, required this.result});

  @override
  Widget build(BuildContext context) {
    final landscape =
        MediaQuery.orientationOf(context) == Orientation.landscape;
    return Dialog(
      insetPadding: const EdgeInsets.all(12),
      constraints: BoxConstraints(maxWidth: landscape ? 580 : 352),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: FutureBuilder<Uri?>(
          future: result,
          builder: (context, snapshot) {
            final uri = snapshot.data;
            final loading = snapshot.connectionState != ConnectionState.done;
            final message = snapshot.hasError
                ? 'Wikipedia could not be reached. Please try again.'
                : uri == null
                ? 'Wikipedia page unavailable.'
                : uri.path == '/wiki/Special:Search'
                ? 'Scan to search Wikipedia.'
                : 'Scan to open Wikipedia.';
            final caption = FittedBox(
              fit: BoxFit.scaleDown,
              child: SizedBox(
                width: landscape ? 252 : 288,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      name,
                      textAlign: TextAlign.center,
                      style: Theme.of(context).textTheme.titleLarge,
                    ),
                    if (!loading) ...[
                      const SizedBox(height: 8),
                      Text(message, textAlign: TextAlign.center),
                    ],
                  ],
                ),
              ),
            );
            final close = TextButton(
              autofocus: true,
              onPressed: () => Navigator.pop(context),
              style: TextButton.styleFrom(minimumSize: const Size(88, 48)),
              child: const Text('Close'),
            );
            final code = loading
                ? const CircularProgressIndicator()
                : uri == null
                ? null
                : FittedBox(
                    fit: BoxFit.scaleDown,
                    child: QrImageView(
                      data: uri.toString(),
                      size: 256,
                      backgroundColor: Colors.white,
                    ),
                  );
            if (landscape && code != null) {
              return Row(
                children: [
                  Expanded(child: code),
                  const SizedBox(width: 16),
                  Expanded(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Flexible(child: caption),
                        const SizedBox(height: 8),
                        close,
                      ],
                    ),
                  ),
                ],
              );
            }
            return Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Flexible(child: caption),
                if (code != null) ...[
                  const SizedBox(height: 16),
                  Flexible(flex: 3, child: code),
                ],
                const SizedBox(height: 8),
                close,
              ],
            );
          },
        ),
      ),
    );
  }
}
