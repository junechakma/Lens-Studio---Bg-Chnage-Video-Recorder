import 'package:flutter/material.dart';
import '../models/models.dart';

class BackgroundSelector extends StatelessWidget {
  final BackgroundEnvironment selected;
  final ValueChanged<BackgroundEnvironment> onSelected;

  const BackgroundSelector({
    super.key,
    required this.selected,
    required this.onSelected,
  });

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.only(left: 16, bottom: 10),
          child: Text(
            'BACKGROUND',
            style: TextStyle(
              fontSize: 10,
              letterSpacing: 2.5,
              color: Colors.white54,
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
        SizedBox(
          height: 88,
          child: ListView.builder(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 12),
            itemCount: kPresetBackgrounds.length,
            itemBuilder: (ctx, i) {
              final bg = kPresetBackgrounds[i];
              final isSelected = selected.id == bg.id;
              return GestureDetector(
                onTap: () => onSelected(bg),
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 200),
                  margin: const EdgeInsets.symmetric(horizontal: 4),
                  width: 72,
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(
                      color: isSelected
                          ? bg.accentColor
                          : Colors.white12,
                      width: isSelected ? 2.5 : 1,
                    ),
                    color: isSelected
                        ? bg.accentColor.withValues(alpha: 0.18)
                        : Colors.white.withValues(alpha: 0.05),
                  ),
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Text(bg.emoji, style: const TextStyle(fontSize: 26)),
                      const SizedBox(height: 5),
                      Text(
                        bg.name,
                        style: TextStyle(
                          fontSize: 9.5,
                          color: isSelected ? bg.accentColor : Colors.white60,
                          fontWeight: isSelected
                              ? FontWeight.w700
                              : FontWeight.w400,
                          letterSpacing: 0.3,
                        ),
                        textAlign: TextAlign.center,
                        overflow: TextOverflow.ellipsis,
                      ),
                      if (isSelected) ...[
                        const SizedBox(height: 4),
                        Container(
                          width: 4,
                          height: 4,
                          decoration: BoxDecoration(
                            color: bg.accentColor,
                            shape: BoxShape.circle,
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              );
            },
          ),
        ),
      ],
    );
  }
}
