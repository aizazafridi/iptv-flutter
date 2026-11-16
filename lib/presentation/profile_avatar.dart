import 'package:flutter/material.dart';
import '../domain/models.dart';

/// Original portraits retain indices 0-7 for saved profile selections.
class ProfileAvatar extends StatelessWidget {
  final int index;
  final double size;
  final bool roundedSquare;
  const ProfileAvatar(
    this.index, {
    super.key,
    this.size = 72,
    this.roundedSquare = false,
  });

  static final assets = List<String>.unmodifiable([
    for (final group in ['original', 'existing', 'new'])
      for (var number = 1; number <= 8; number++)
        'assets/avatars/photos/${group}_${number.toString().padLeft(2, '0')}.webp',
  ]);
  static final names = List<String>.unmodifiable([
    for (var i = 1; i <= profileAvatarCount; i++) 'Cinema portrait $i',
  ]);

  @override
  Widget build(BuildContext context) {
    final selected = index.clamp(0, assets.length - 1);
    final image = Image.asset(
      assets[selected],
      width: size,
      height: size,
      fit: BoxFit.cover,
      cacheWidth: 256,
      excludeFromSemantics: true,
      errorBuilder: (_, _, _) => SizedBox(
        width: size,
        height: size,
        child: const ColoredBox(
          color: Colors.indigo,
          child: Center(child: Icon(Icons.person, color: Colors.white)),
        ),
      ),
    );
    return Semantics(
      label: names[selected],
      image: true,
      child: roundedSquare
          ? ClipRRect(borderRadius: BorderRadius.circular(16), child: image)
          : ClipOval(child: image),
    );
  }
}
