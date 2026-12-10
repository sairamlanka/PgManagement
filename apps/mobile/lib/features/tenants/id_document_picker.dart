import 'dart:io';

import 'package:image_picker/image_picker.dart';
import 'package:material_ui/material_ui.dart';

/// Picks a photo of one side of the tenant's Aadhaar. Images are resized to keep uploads under 5 MB.
class IdDocumentPicker extends StatelessWidget {
  const IdDocumentPicker({super.key, required this.label, required this.path, required this.onPicked});
  final String label;
  final String? path;
  final ValueChanged<String?> onPicked;

  Future<void> _pick(BuildContext context) async {
    final source = await showModalBottomSheet<ImageSource>(
      context: context,
      builder: (ctx) => SafeArea(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          ListTile(leading: const Icon(Icons.photo_camera), title: const Text('Take photo'), onTap: () => Navigator.pop(ctx, ImageSource.camera)),
          ListTile(leading: const Icon(Icons.photo_library), title: const Text('Choose from gallery'), onTap: () => Navigator.pop(ctx, ImageSource.gallery)),
        ]),
      ),
    );
    if (source == null) return;
    final file = await ImagePicker().pickImage(source: source, maxWidth: 1600, maxHeight: 1600, imageQuality: 80);
    onPicked(file?.path);
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return InkWell(
      onTap: () => _pick(context),
      borderRadius: BorderRadius.circular(12),
      child: Container(
        height: 110,
        decoration: BoxDecoration(border: Border.all(color: scheme.outline), borderRadius: BorderRadius.circular(12)),
        clipBehavior: Clip.antiAlias,
        child: path == null
            ? Column(mainAxisAlignment: MainAxisAlignment.center, children: [
                Icon(Icons.badge_outlined, color: scheme.primary),
                const SizedBox(height: 6),
                Text(label),
              ])
            : Stack(fit: StackFit.expand, children: [
                Image.file(File(path!), fit: BoxFit.cover),
                Positioned(
                  right: 4,
                  top: 4,
                  child: IconButton.filledTonal(
                    tooltip: 'Remove',
                    icon: const Icon(Icons.close, size: 18),
                    onPressed: () => onPicked(null),
                  ),
                ),
              ]),
      ),
    );
  }
}
