import 'stremora_theme.dart';
import 'package:flutter/material.dart';
import '../domain/models.dart';

/// Startup checks reflect completed work, never elapsed animation time.
class ProfileLoading extends StatefulWidget {
  final AccountProfile profile;
  final Offset origin;
  final double progress;
  final bool profileLoaded, historyLoaded, contentPrepared;
  const ProfileLoading({
    super.key,
    required this.profile,
    required this.origin,
    required this.progress,
    this.profileLoaded = false,
    this.historyLoaded = false,
    this.contentPrepared = false,
  });
  @override
  State<ProfileLoading> createState() => ProfileLoadingState();
}

class ProfileLoadingState extends State<ProfileLoading> {
  Future<void> finish() async {
    // Let the final completed check render before entering the dashboard.
    await WidgetsBinding.instance.endOfFrame;
  }

  Widget stage(String label, bool complete, bool active) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 9),
    child: Row(
      children: [
        SizedBox(
          width: 20,
          height: 20,
          child: complete
              ? Icon(
                  Icons.check_circle,
                  size: 20,
                  color: context.skin.tint(0xff548fff),
                )
              : active
              ? CircularProgressIndicator(
                  strokeWidth: 2,
                  color: context.skin.tint(0xff8cbdff),
                )
              : Icon(
                  Icons.circle_outlined,
                  size: 20,
                  color: context.skin.dim(0xff69788f),
                ),
        ),
        const SizedBox(width: 20),
        Expanded(
          child: Text(
            label,
            style: TextStyle(
              color: context.skin.dim(0xffe3e9f3),
              fontSize: 14,
              fontWeight: FontWeight.w500,
            ),
          ),
        ),
      ],
    ),
  );

  @override
  Widget build(BuildContext context) => DecoratedBox(
    decoration: BoxDecoration(
      color: context.skin.background,
      gradient: context.skin.prefs['backgroundStyle'] == 'solid'
          ? null
          : RadialGradient(
              center: Alignment(0.3, 0.1),
              radius: 1.15,
              colors: [
                context.skin.panel(0xff102442),
                context.skin.canvas(0xff050c1b),
                context.skin.canvas(0xff020611),
              ],
            ),
    ),
    child: Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            SizedBox(
              width: 148,
              height: 148,
              child: Stack(
                alignment: Alignment.center,
                children: [
                  Container(
                    width: 136,
                    height: 136,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      boxShadow: [
                        BoxShadow(
                          color: context.skin
                              .active(const Color(0xff2687ff))
                              .withValues(alpha: 0.12),
                          blurRadius: 24,
                          spreadRadius: 3,
                        ),
                      ],
                    ),
                  ),
                  Positioned.fill(
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: context.skin.tint(0xff67b6ff),
                      backgroundColor: context.skin.panel(0xff10233e),
                      semanticsLabel: 'Preparing your profile',
                    ),
                  ),
                  Text.rich(
                    TextSpan(
                      children: [
                        TextSpan(
                          text: 'St',
                          style: TextStyle(
                            color: context.skin.tint(0xff579dff),
                          ),
                        ),
                        TextSpan(
                          text: 'reamora',
                          style: TextStyle(color: context.skin.dim(0xffe7f0ff)),
                        ),
                      ],
                    ),
                    style: TextStyle(fontSize: 25, fontWeight: FontWeight.w700),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 26),
            Text(
              'Getting your experience ready...',
              textAlign: TextAlign.center,
              style: TextStyle(
                color: context.skin.text,
                fontSize: 17,
                fontWeight: FontWeight.w600,
              ),
            ),
            const SizedBox(height: 25),
            SizedBox(
              width: 245,
              child: Column(
                children: [
                  stage(
                    'Loading profile',
                    widget.profileLoaded,
                    !widget.profileLoaded,
                  ),
                  stage(
                    'Syncing watch history',
                    widget.historyLoaded,
                    widget.profileLoaded && !widget.historyLoaded,
                  ),
                  stage(
                    'Preparing content',
                    widget.contentPrepared,
                    widget.historyLoaded && !widget.contentPrepared,
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    ),
  );
}
