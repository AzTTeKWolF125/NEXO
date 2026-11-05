import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';

class NativePlayerView extends StatefulWidget {
  final String resizeMode;

  const NativePlayerView({
    super.key,
    this.resizeMode = 'fit',
  });

  @override
  State<NativePlayerView> createState() => _NativePlayerViewState();
}

class _NativePlayerViewState extends State<NativePlayerView> {
  Widget _nativeView() {
    const viewType = 'nexo/native_player_view';
    return PlatformViewLink(
      viewType: viewType,
      surfaceFactory: (context, controller) => AndroidViewSurface(
        controller: controller as AndroidViewController,
        hitTestBehavior: PlatformViewHitTestBehavior.transparent,
        gestureRecognizers: const {},
      ),
      onCreatePlatformView: (params) {
        return PlatformViewsService.initSurfaceAndroidView(
          id: params.id,
          viewType: viewType,
          layoutDirection: TextDirection.ltr,
          creationParams: null,
          creationParamsCodec: const StandardMessageCodec(),
          onFocus: () => params.onFocusChanged(true),
        )
          ..addOnPlatformViewCreatedListener(params.onPlatformViewCreated)
          ..create();
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    if (defaultTargetPlatform != TargetPlatform.android) {
      return const ColoredBox(color: Colors.black);
    }

    // PlatformViewLink creates its own FocusNode. The video has no native
    // controls: allowing that node into D-pad traversal sends the first keys
    // to Android's empty SurfaceView instead of our Flutter controls.
    return ExcludeFocus(
      child: ColoredBox(
        color: Colors.black,
        child: SizedBox.expand(child: _nativeView()),
      ),
    );
  }
}
