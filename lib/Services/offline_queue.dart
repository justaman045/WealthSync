// lib/Services/offline_queue.dart

import 'dart:async';
import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:universal_io/io.dart';
import 'package:money_control/Utils/op_queue.dart';

class OfflineQueueService {
  // Serialize concurrent saves so reads/writes don't interleave.
  static const String _prefsKey = 'offline_queue';

  /// Test seam: where the queue is stored.
  ///
  /// `null` = the real store (a file in the app documents directory,
  /// SharedPreferences on web). Set it to an in-memory map to drive the queue
  /// without a device — `getApplicationDocumentsDirectory()` needs a platform
  /// channel, so the real store is unreachable in a unit test.
  @visibleForTesting
  static Map<String, String>? storageOverride;

  /// Clears the test seam. Called by the tests' tear-down.
  @visibleForTesting
  static void resetForTest() {
    storageOverride = null;
  }

  static Future<File> _getFile() async {
    final dir = await getApplicationDocumentsDirectory();
    return File("${dir.path}/offline_queue.json");
  }

  static Future<String?> _readData() async {
    final override = storageOverride;
    if (override != null) return override[_prefsKey];
    if (kIsWeb) {
      final prefs = await SharedPreferences.getInstance();
      return prefs.getString(_prefsKey);
    }
    final file = await _getFile();
    if (!await file.exists()) return null;
    return file.readAsString();
  }

  static Future<void> _writeData(String data) async {
    final override = storageOverride;
    if (override != null) {
      override[_prefsKey] = data;
      return;
    }
    if (kIsWeb) {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_prefsKey, data);
      return;
    }
    final file = await _getFile();
    await _atomicWrite(file, data);
  }

  // Atomic write: write to a temp file then rename to avoid partial-write corruption.
  static Future<void> _atomicWrite(File file, String data) async {
    final tmp = File('${file.path}.tmp');
    await tmp.writeAsString(data);
    await tmp.rename(file.path);
  }

  // Serialize all saves through a small FIFO. The returned future completes
  // only once THIS op has actually run — see OpQueue for why that matters.
  static final OpQueue _queue = OpQueue();

  static Future<void> _enqueue(Future<void> Function() op) => _queue.add(op);

  // Recursively convert Timestamp / DateTime to ISO-8601 strings.
  // Strips FieldValue sentinels (serverTimestamp, delete, etc.) that break jsonEncode.
  static dynamic _sanitizeValue(dynamic value) {
    if (value is FieldValue) return Timestamp.now().toDate().toIso8601String();
    if (value is Timestamp) return value.toDate().toIso8601String();
    if (value is DateTime) return value.toIso8601String();
    if (value is Map<String, dynamic>) return _sanitize(value);
    if (value is List) return value.map(_sanitizeValue).toList();
    return value;
  }

  static Map<String, dynamic> _sanitize(Map<String, dynamic> raw) {
    return raw.map((k, v) => MapEntry(k, _sanitizeValue(v)));
  }

  static List<dynamic> _safeDecodeList(String? raw) {
    if (raw == null) return [];
    try {
      final decoded = jsonDecode(raw);
      return decoded is List ? decoded : <dynamic>[];
    } catch (e) {
      debugPrint('Offline queue JSON decode error: $e');
      return [];
    }
  }

  static Future<void> savePending(Map<String, dynamic> tx) {
    return _enqueue(() async {
      try {
        final user = FirebaseAuth.instance.currentUser;
        final email = user?.email;
        final uid = user?.uid;
        if (email != null) {
          tx['ownerEmail'] = email;
        }
        if (uid != null) {
          tx['ownerUid'] = uid;
        }
      } catch (_) {}
      final raw = await _readData();
      final list = _safeDecodeList(raw);
      list.add(_sanitize(tx));
      await _writeData(jsonEncode(list));
    });
  }

  static Future<List<Map<String, dynamic>>> loadPending() async {
    final raw = await _readData();
    if (raw == null) return [];

    List<dynamic> list;
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! List) {
        await _writeData('[]');
        return [];
      }
      list = decoded;
    } catch (e) {
      debugPrint('Offline queue JSON decode error: $e');
      await _writeData('[]');
      return [];
    }

    return list.map((e) {
      if (e is! Map) return <String, dynamic>{};
      final m = Map<String, dynamic>.from(e);
      try {
        if (m['date'] is String) {
          m['date'] = Timestamp.fromDate(DateTime.parse(m['date'] as String));
        }
      } catch (e) {
        debugPrint('Offline queue date parse error: $e');
        m['date'] = Timestamp.now();
      }
      try {
        if (m['createdAt'] is String) {
          m['createdAt'] =
              Timestamp.fromDate(DateTime.parse(m['createdAt'] as String));
        }
      } catch (e) {
        debugPrint('Offline queue createdAt parse error: $e');
        m['createdAt'] = Timestamp.now();
      }
      return m;
    }).toList();
  }

  static Future<void> removeFirst() {
    return _enqueue(() async {
      final raw = await _readData();
      if (raw == null) return;
      final list = _safeDecodeList(raw);
      if (list.isNotEmpty) list.removeAt(0);
      await _writeData(jsonEncode(list));
    });
  }

  static Future<void> clearPending() {
    return _enqueue(() async {
      await _writeData('[]');
    });
  }
}
