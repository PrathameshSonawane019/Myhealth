import 'dart:io';

import 'package:camera/camera.dart' as camera;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';

abstract interface class FoodCamera {
  Widget preview();
  Future<File> takePhoto();
  Future<void> flash(bool enabled);
  Future<void> dispose();
}

abstract interface class FoodDevice {
  Future<FoodCamera> openCamera();
  Future<File?> gallery();
  Future<File?> recoverGallery();
  Future<List<String>> barcodes(File photo);
  Future<void> settings();
}

class FoodCameraException implements Exception {
  const FoodCameraException({this.permissionDenied = false});
  final bool permissionDenied;
}

class AndroidFoodDevice implements FoodDevice {
  const AndroidFoodDevice();
  static const _bridge = MethodChannel('transformation/local');

  @override
  Future<FoodCamera> openCamera() async {
    camera.CameraController? controller;
    try {
      final cameras = await camera.availableCameras();
      final back = cameras.where(
        (device) => device.lensDirection == camera.CameraLensDirection.back,
      );
      final selected = back.firstOrNull ?? cameras.firstOrNull;
      if (selected == null) throw const FoodCameraException();
      controller = camera.CameraController(
        selected,
        camera.ResolutionPreset.high,
        enableAudio: false,
      );
      await controller.initialize();
      try {
        await controller.setFlashMode(camera.FlashMode.off);
      } on camera.CameraException {
        // Some camera implementations do not expose flash control.
      }
      return _CameraFeed(controller);
    } on camera.CameraException catch (error) {
      await controller?.dispose();
      throw FoodCameraException(
        permissionDenied:
            error.code.contains('AccessDenied') ||
            error.code.contains('AccessRestricted'),
      );
    }
  }

  @override
  Future<File?> gallery() async {
    final picked = await ImagePicker().pickImage(
      source: ImageSource.gallery,
      maxWidth: 2200,
      maxHeight: 2200,
    );
    return picked == null ? null : File(picked.path);
  }

  @override
  Future<File?> recoverGallery() async {
    final response = await ImagePicker().retrieveLostData();
    final files = response.files;
    return files == null || files.isEmpty ? null : File(files.first.path);
  }

  @override
  Future<List<String>> barcodes(File photo) async =>
      await _bridge.invokeListMethod<String>('decodeFoodBarcode', photo.path) ??
      const [];

  @override
  Future<void> settings() => _bridge.invokeMethod('cameraSettings');
}

class _CameraFeed implements FoodCamera {
  _CameraFeed(this.controller);
  final camera.CameraController controller;

  @override
  Widget preview() => Center(child: camera.CameraPreview(controller));

  @override
  Future<File> takePhoto() async => File((await controller.takePicture()).path);

  @override
  Future<void> flash(bool enabled) => controller.setFlashMode(
    enabled ? camera.FlashMode.torch : camera.FlashMode.off,
  );

  @override
  Future<void> dispose() => controller.dispose();
}
