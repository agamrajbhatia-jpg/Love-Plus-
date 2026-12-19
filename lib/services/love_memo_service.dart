import 'dart:convert';
import 'dart:typed_data';
import 'package:firebase_ai/firebase_ai.dart';

class LoveMemoService {
  final model = FirebaseAI.vertexAI().generativeModel(model: 'gemini-2.5-flash-lite');

  Future<String> generateMemo(String topic) async {
    try {
      final prompt = 'Write a short, highly romantic virtual love letter focusing on $topic. Keep it under 3 sentences.';
      final response = await model.generateContent([Content.text(prompt)]);
      
      if (response.text != null && response.text!.trim().isNotEmpty) {
        return response.text!.trim();
      } else {
        return "My love for you leaves me speechless...";
      }
    } catch (e) {
      return "Even though my heart is full, I couldn't find the right words right now... (Error: $e)";
    }
  }

  /// Makes the AI couple photo for the photo editor with Gemini's image model
  /// ("Nano Banana") through Firebase AI Logic, using both partners' photos as
  /// the identity reference. Returns a `data:` URL, or null if nothing came back.
  /// Throws on a real failure so the screen can show its error.
  Future<String?> generateCouplePhoto({
    required String scene,
    required Uint8List userPhoto,
    required Uint8List partnerPhoto,
  }) async {
    final imageModel = FirebaseAI.vertexAI(location: 'global').generativeModel(
      model: 'gemini-2.5-flash-image',
      generationConfig: GenerationConfig(
        responseModalities: [ResponseModalities.text, ResponseModalities.image],
      ),
    );

    final cleanScene = scene.trim().isEmpty
        ? 'a candid, cozy date night together, smiling at each other'
        : scene.trim();
    final prompt =
        'Create one photorealistic, high quality photo of the couple shown in '
        'the two reference photos: the first photo is one partner and the '
        'second photo is the other partner. Keep each person\'s face, skin '
        'tone, hair and identity exactly as in their reference photo. Scene: '
        '$cleanScene. Romantic mood, cinematic soft lighting, natural poses, '
        'shot on a 35mm lens, vivid but natural colors. No text, no watermark.';

    final response = await imageModel.generateContent([
      Content.multi([
        TextPart(prompt),
        InlineDataPart(_mimeOf(userPhoto), userPhoto),
        InlineDataPart(_mimeOf(partnerPhoto), partnerPhoto),
      ]),
    ]).timeout(const Duration(seconds: 120));

    for (final part in response.inlineDataParts) {
      if (part.mimeType.startsWith('image/') && part.bytes.isNotEmpty) {
        return 'data:${part.mimeType};base64,${base64Encode(part.bytes)}';
      }
    }
    return null;
  }

  static String _mimeOf(Uint8List bytes) {
    if (bytes.length > 4 && bytes[0] == 0x89 && bytes[1] == 0x50) return 'image/png';
    if (bytes.length > 12 && bytes[8] == 0x57 && bytes[9] == 0x45) return 'image/webp';
    if (bytes.length > 12 && bytes[4] == 0x66 && bytes[5] == 0x74 && bytes[6] == 0x79) {
      return 'image/heic';
    }
    return 'image/jpeg';
  }

  Future<Uint8List?> generateImageScenario(Uint8List referenceImage, String scenario) async {
    try {
      final imagen = FirebaseAI.vertexAI().imagenModel(model: 'imagen-3.0-capability-001');

      final inlineImage = ImagenInlineImage(bytesBase64Encoded: referenceImage, mimeType: 'image/jpeg');

      final subject = ImagenSubjectReference(
        image: inlineImage,
        referenceId: 1,
        subjectType: ImagenSubjectReferenceType.person,
      );

      final response = await imagen.editImage(
        [subject],
        '$scenario [1]',
      );

      if (response.images.isNotEmpty) {
        return response.images.first.bytesBase64Encoded;
      }
      return null;
    } catch (e) {
      print("Imagen generation failed: $e");
      return null;
    }
  }
}

