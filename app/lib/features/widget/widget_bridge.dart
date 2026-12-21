import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:home_widget/home_widget.dart';

import 'widget_actions.dart';
import 'widget_snapshot.dart';

/// Android class of the widget provider (`PaperdeckWidgetProvider.kt`).
const widgetProviderClass = 'at.daschmidt.paperdeck.PaperdeckWidgetProvider';

/// Android class of the quick-access bar (`PaperdeckQuickWidgetProvider.kt`), which shows the inbox badge.
const quickWidgetProviderClass = 'at.daschmidt.paperdeck.PaperdeckQuickWidgetProvider';

/// Link between the app and the home-screen widget: shares the snapshot and delivers widget taps.
abstract class WidgetBridge {
  /// Whether this platform has a widget at all (Android only).
  bool get supported;

  /// Stores the snapshot for the widget and asks it to redraw.
  Future<void> publish(WidgetSnapshot snapshot);

  /// Only records that a push arrived after the last snapshot and redraws. Safe in background isolates:
  /// no network, no provider container.
  Future<void> markNew();

  /// Taps on the widget: the one that started the app first, then every later one.
  Stream<WidgetAction> get launches;
}

/// Backed by the `home_widget` plugin (its own SharedPreferences, read by the native provider).
class HomeWidgetBridge implements WidgetBridge {
  const HomeWidgetBridge();

  @override
  bool get supported => defaultTargetPlatform == TargetPlatform.android;

  Future<void> _redraw() async {
    await HomeWidget.updateWidget(qualifiedAndroidName: widgetProviderClass);
    await HomeWidget.updateWidget(qualifiedAndroidName: quickWidgetProviderClass);
  }

  @override
  Future<void> publish(WidgetSnapshot snapshot) async {
    for (final entry in snapshot.toPrefs().entries) {
      await HomeWidget.saveWidgetData<Object>(entry.key, entry.value);
    }
    await _redraw();
  }

  @override
  Future<void> markNew() async {
    if (!supported) return;
    await HomeWidget.saveWidgetData<int>(WidgetKeys.newAt, DateTime.now().millisecondsSinceEpoch);
    await _redraw();
  }

  @override
  Stream<WidgetAction> get launches => HomeWidget.launches<WidgetAction>(parseWidgetUri);
}

/// Used where no widget exists (iOS, desktop, tests).
class NoWidgetBridge implements WidgetBridge {
  const NoWidgetBridge();

  @override
  bool get supported => false;

  @override
  Future<void> publish(WidgetSnapshot snapshot) async {}

  @override
  Future<void> markNew() async {}

  @override
  Stream<WidgetAction> get launches => const Stream.empty();
}

final widgetBridgeProvider = Provider<WidgetBridge>(
  (ref) => defaultTargetPlatform == TargetPlatform.android ? const HomeWidgetBridge() : const NoWidgetBridge(),
);
