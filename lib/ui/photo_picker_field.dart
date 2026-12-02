import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';

import '../data/photos.dart';

/// Where a photo comes from. Injected so tests can run without a camera.
typedef PickPhoto = Future<Uint8List?> Function(ImageSource source);

/// Default picker: camera or library, already downscaled by the platform.
Future<Uint8List?> pickWithImagePicker(ImageSource source) async {
  final file = await ImagePicker().pickImage(
    source: source,
    maxWidth: maxPhotoSide.toDouble(),
    maxHeight: maxPhotoSide.toDouble(),
    imageQuality: 90, // also makes iOS hand over JPEG instead of HEIC
  );
  return file?.readAsBytes();
}

/// "Photos (optional)" section of the report form: up to
/// [maxPhotosPerReport] thumbnails with remove buttons and an add button.
class PhotoPickerField extends StatefulWidget {
  const PhotoPickerField({
    super.key,
    required this.photos,
    required this.onChanged,
    this.pick = pickWithImagePicker,
    this.showHeader = true,
  });

  /// Off when the screen already says "Add a photo".
  final bool showHeader;

  final List<ReportPhoto> photos;
  final ValueChanged<List<ReportPhoto>> onChanged;
  final PickPhoto pick;

  @override
  State<PhotoPickerField> createState() => _PhotoPickerFieldState();
}

class _PhotoPickerFieldState extends State<PhotoPickerField> {
  bool _busy = false;

  Future<void> _add() async {
    final source = await showModalBottomSheet<ImageSource>(
      context: context,
      showDragHandle: true,
      builder: (c) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: const Icon(Icons.photo_camera),
              title: const Text('Take a photo'),
              onTap: () => Navigator.pop(c, ImageSource.camera),
            ),
            ListTile(
              leading: const Icon(Icons.photo_library),
              title: const Text('Choose from library'),
              onTap: () => Navigator.pop(c, ImageSource.gallery),
            ),
          ],
        ),
      ),
    );
    if (source == null || !mounted) return;
    setState(() => _busy = true);
    try {
      final raw = await widget.pick(source);
      if (raw == null) return;
      final photo = await cleanPhoto(raw);
      widget.onChanged([...widget.photos, photo]);
    } on UnsupportedPhoto catch (e) {
      _snack(e.toString());
    } catch (_) {
      _snack(source == ImageSource.camera
          ? 'Could not open the camera. Check the app\'s camera permission.'
          : 'Could not open your photos. Check the app\'s photo permission.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _snack(String m) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(m)));
  }

  @override
  Widget build(BuildContext context) {
    final photos = widget.photos;
    final full = photos.length >= maxPhotosPerReport;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (widget.showHeader) ...[
          Text('Photos (optional)', style: Theme.of(context).textTheme.titleMedium),
          const SizedBox(height: 4),
        ],
        Text(
          'Up to $maxPhotosPerReport photos of what you checked. Location data is '
          'removed from them. Please avoid people\'s faces.',
          style: Theme.of(context).textTheme.bodySmall,
        ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final (i, p) in photos.indexed)
              Stack(
                children: [
                  ClipRRect(
                    borderRadius: BorderRadius.circular(8),
                    child: Image.memory(
                      p.jpeg,
                      width: 88,
                      height: 88,
                      fit: BoxFit.cover,
                      semanticLabel: 'Photo ${i + 1}',
                    ),
                  ),
                  Positioned(
                    top: 0,
                    right: 0,
                    child: IconButton.filledTonal(
                      visualDensity: VisualDensity.compact,
                      iconSize: 18,
                      tooltip: 'Remove photo ${i + 1}',
                      icon: const Icon(Icons.close),
                      onPressed: () => widget.onChanged([...photos]..removeAt(i)),
                    ),
                  ),
                ],
              ),
            if (!full)
              SizedBox(
                width: 88,
                height: 88,
                child: OutlinedButton(
                  style: OutlinedButton.styleFrom(
                    padding: EdgeInsets.zero,
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                  ),
                  onPressed: _busy ? null : _add,
                  child: _busy
                      ? const SizedBox.square(dimension: 20, child: CircularProgressIndicator(strokeWidth: 2))
                      : const Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [Icon(Icons.add_a_photo), SizedBox(height: 4), Text('Add photo')],
                        ),
                ),
              ),
          ],
        ),
      ],
    );
  }
}
