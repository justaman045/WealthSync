// Generates a self-contained HTML test report from `dart test` protocol JSON
// files produced by `flutter test --file-reporter json:<path>` (unit/widget
// tests and integration tests), embedding failure screenshots as base64.
//
// Usage:
//   dart run tool/generate_test_report.dart \
//     --unit=build/report/unit.json \
//     --integration=parts/a.json,parts/b.json \
//     --selected=build/report/selected_files.txt \
//     --screenshots=build/report/screenshots \
//     --out=build/report/report.html
//
// --integration accepts a comma-separated list of JSON reporter files (one per
// `flutter test` invocation); each file is parsed independently so test IDs
// that restart across runs never collide.
//
// --selected points at the scope manifest the E2E runner writes: the exact
// list of files the run was supposed to cover. It matters because the report
// cannot tell "not selected for this run" from "selected but never executed",
// and it used to guess wrong in the dangerous direction.
//
// --require-all turns "not selected for this run" into an ERROR. CI always
// passes it: the release gate must cover EVERY integration test file, so a
// partial suite can never produce a green report again. Without the flag the
// out-of-scope files are only reported, which is the right behaviour for a
// local subset run and the wrong one for a release gate.
//
// All arguments are optional; a report built with NO arguments produces a
// "no data" note and exit code 0 (so CI artifacts are still uploaded on red
// runs). An argument that IS given but points at a missing file is a missing
// RESULT, and that is an error — see below.
//
// EXIT CODE: the tool exits 1 when it finds a problem it cannot explain
// away — a scope manifest that is missing, a requested results file that is
// missing, an integration file INSIDE the scope that produced no result, or
// a failing integration test. The report is still written first, so the
// artifact explains itself.
//
// WHY the exit code matters: the report is the artefact a human (or an agent)
// reads before trusting a release. It used to render "INTERRUPTED / not
// executed" rows that were counted by NOTHING — the summary said "0 failed,
// 0 skipped" and the process exited 0. A report that screams that 22 files
// never ran while reporting success is exactly the false green this tool
// exists to prevent.

import 'dart:convert';
import 'dart:io';

class _TestResult {
  _TestResult(this.name, this.suite);
  final String name;
  final String suite;
  String status = 'pending'; // success | failure | skipped
  int timeMs = 0;
  String? error;
  String? stackTrace;
}

/// The outcome of one report generation.
///
/// [errors] is the list of problems that make the run untrustworthy. It is
/// non-empty exactly when the process must exit non-zero.
class ReportOutcome {
  const ReportOutcome({
    required this.passed,
    required this.failed,
    required this.skipped,
    required this.interrupted,
    required this.outOfScope,
    required this.errors,
    required this.html,
  });

  final int passed;
  final int failed;
  final int skipped;

  /// Files that were INSIDE the run's scope but produced no test result.
  ///
  /// This is an error, never a formality: the runner selected them, so the
  /// run was supposed to cover them.
  final int interrupted;

  /// Files that exist in integration_test/ but were not part of this run.
  ///
  /// Not an error — the master-push release gate deliberately runs a subset.
  /// They are reported so nobody wonders where they went.
  final List<String> outOfScope;

  final List<String> errors;
  final String html;

  bool get hasErrors => errors.isNotEmpty;
}

Future<List<_TestResult>> _parseResults(String path, {String? suiteLabel}) async {
  final file = File(path);
  if (!file.existsSync()) {
    stderr.writeln('WARNING: results file not found: $path');
    return [];
  }

  final tests = <int, _TestResult>{};
  var suiteCounter = 0;
  for (final line in file.readAsLinesSync()) {
    if (line.trim().isEmpty) continue;
    Object? decoded;
    try {
      decoded = jsonDecode(line);
    } catch (_) {
      continue;
    }
    if (decoded is! Map) continue;
    final map = decoded;
    final type = map['type'];
    if (type == 'testStart') {
      final testObj = map['test'];
      if (testObj is! Map) continue;
      final id = testObj['id'];
      if (id is! int) continue;
      final hidden = testObj['hidden'] == true;
      if (hidden) continue;
      final name = testObj['name'];
      // Integration test JSON urls resolve to framework files (widget_tester.dart,
      // integration_test.dart) rather than the *_test.dart file that was run, so
      // the caller passes the part-file base name as the suite label.
      final suite = (suiteLabel != null && suiteLabel.isNotEmpty)
          ? suiteLabel
          : (testObj['url'] is String && (testObj['url'] as String).isNotEmpty)
              ? (testObj['url'] as String).split('/').last
              : 'suite-${suiteCounter++}';
      tests[id] = _TestResult(name is String ? name : 'test $id', suite);
    } else if (type == 'testDone') {
      final id = map['testID'];
      if (id is! int || !tests.containsKey(id)) continue;
      if (map['hidden'] == true) {
        tests.remove(id);
        continue;
      }
      final test = tests[id]!;
      final result = map['result'];
      if (result is String) {
        test.status = result == 'success'
            ? 'success'
            : result == 'skipped'
                ? 'skipped'
                : 'failure';
      }
      final time = map['time'];
      if (time is int) test.timeMs = time;
    } else if (type == 'error') {
      final id = map['testID'];
      if (id is! int || !tests.containsKey(id)) continue;
      final test = tests[id]!;
      final error = map['error'];
      final stack = map['stackTrace'];
      if (error is String && test.error == null) test.error = error;
      if (stack is String && test.stackTrace == null) test.stackTrace = stack;
    }
  }
  final list = tests.values.toList();
  list.sort((a, b) => a.suite.compareTo(b.suite));
  return list;
}

/// Total base64 budget for embedded screenshots. Screenshots are inlined into
/// the HTML so the artifact is self-contained, but base64 inflates by ~33% and
/// a full suite produces one `result_*.png` per test — embedding all of them
/// unbounded produced multi-tens-of-MB reports. Past this budget the remaining
/// screenshots are listed but not inlined.
const int _maxEmbeddedBytes = 40 * 1024 * 1024;

List<Map<String, String>> _loadScreenshots(String dirPath) {
  final dir = Directory(dirPath);
  if (!dir.existsSync()) return [];
  final out = <Map<String, String>>[];
  var embeddedBytes = 0;
  var skipped = 0;
  for (final entry in dir.listSync(followLinks: false)) {
    if (entry is! File || !entry.path.endsWith('.png')) continue;
    try {
      final bytes = entry.readAsBytesSync();
      if (bytes.isEmpty) continue;
      // base64 grows bytes by ~4/3; budget on the encoded size.
      final projected = embeddedBytes + ((bytes.length * 4) ~/ 3);
      if (projected > _maxEmbeddedBytes) {
        skipped++;
        continue;
      }
      final base64 = base64Encode(bytes);
      embeddedBytes += base64.length;
      out.add({'name': entry.uri.pathSegments.last, 'data': base64});
    } catch (_) {}
  }
  if (skipped > 0) {
    stderr.writeln(
      'Note: $skipped screenshot(s) omitted from the HTML — the '
      '${_maxEmbeddedBytes ~/ (1024 * 1024)}MB embed budget was reached. '
      'They are still present on disk.',
    );
  }
  out.sort((a, b) => a['name']!.compareTo(b['name']!));
  return out;
}

String _sanitize(String value) {
  final cleaned =
      value.replaceAll(RegExp(r'[^\w]'), '_').replaceAll(RegExp(r'_+'), '_');
  return cleaned.length > 60 ? cleaned.substring(0, 60) : cleaned;
}

String _fmtDuration(int ms) {
  if (ms <= 0) return '';
  final s = (ms / 1000).round();
  if (s < 60) return '${s}s';
  return '${s ~/ 60}m ${s % 60}s';
}

String _escapeHtml(String s) => s
    .replaceAll('&', '&amp;')
    .replaceAll('<', '&lt;')
    .replaceAll('>', '&gt;')
    .replaceAll('"', '&quot;');

/// Builds the report and reports every problem it found.
///
/// Split out of `main` so a unit test can exercise it directly. The report is
/// the artefact a human reads before trusting a release, so its own failure
/// modes need a test rather than a CI run to reveal them.
Future<ReportOutcome> buildReport({
  required String unitPath,
  required String integrationPath,
  required String screenshotsDir,
  required String selectedPath,
  String integrationTestDir = 'integration_test',
  bool requireAll = false,
}) async {
  final errors = <String>[];

  final unitResults = unitPath.isEmpty ? <_TestResult>[] : await _parseResults(unitPath);
  // A requested results file that is not there is a missing result, not a
  // report with nothing to say. Say so instead of quietly rendering an
  // empty section.
  if (unitPath.isNotEmpty && !File(unitPath).existsSync()) {
    errors.add(
      'The unit results file is missing: $unitPath. The unit suite produced '
      'no report, so its result cannot be claimed as green.',
    );
  }

  final integrationResults = <_TestResult>[];
  if (integrationPath.isNotEmpty) {
    for (final p in integrationPath.split(',')) {
      final trimmed = p.trim();
      if (trimmed.isEmpty) continue;
      // Part files are named <basename>.json under build/report/parts (set by
      // tool/run_integration_tests.sh). Derive the suite label from that name
      // so INTERRUPTED matching works: integration JSON urls point at framework
      // files, not the *_test.dart that actually ran.
      final base = trimmed.split('/').last;
      final label = base.endsWith('.json')
          ? '${base.substring(0, base.length - 5)}.dart'
          : '';
      integrationResults.addAll(await _parseResults(trimmed, suiteLabel: label));
    }
  }

  // Every file that exists in integration_test/.
  final allSuiteFiles = <String>[];
  final testDir = Directory(integrationTestDir);
  if (testDir.existsSync()) {
    for (final entry in testDir.listSync(followLinks: false)) {
      if (entry is File && entry.path.endsWith('_test.dart')) {
        allSuiteFiles.add(entry.uri.pathSegments.last);
      }
    }
    allSuiteFiles.sort();
  }

  // THE SCOPE OF THE RUN.
  //
  // The scope manifest (written by tool/run_integration_tests.sh before the
  // first file runs) names the files the run was supposed to cover. Without
  // it the scope is assumed to be the whole directory — which is wrong for
  // the master-push release gate, that runs a four-file subset. The old
  // assumption rendered the 22 unselected files as INTERRUPTED: a false red
  // that also made the report look like it had 22 unexplained holes.
  final List<String> expectedSuites;
  final bool scopeIsExplicit;
  if (selectedPath.isNotEmpty) {
    final manifest = File(selectedPath);
    if (!manifest.existsSync()) {
      errors.add(
        'The selected-files manifest is missing: $selectedPath. The runner '
        'writes it before the first file runs, so its absence means the run '
        'never got that far and no integration result can be trusted.',
      );
      // Best effort: fall back to the whole directory so the report still
      // shows what it can.
      expectedSuites = List<String>.from(allSuiteFiles);
      scopeIsExplicit = false;
    } else {
      expectedSuites = manifest
          .readAsLinesSync()
          .map((l) => l.trim())
          .where((l) => l.isNotEmpty)
          .toList();
      scopeIsExplicit = true;
    }
  } else {
    expectedSuites = List<String>.from(allSuiteFiles);
    scopeIsExplicit = false;
  }

  // Files that exist but were not part of this run.
  //
  // With `requireAll` (the release-gate mode) an out-of-scope file is NOT a
  // formality — it is an ERROR. The whole point of the flag is that the
  // release gate must run EVERY integration file, so a subset run can never
  // produce a green report again. That is the exact regression this tool
  // exists to prevent: a subset made the other 22 files "not part of this
  // run", which is a perfectly reasonable sentence and a perfectly
  // unreasonable release.
  final outOfScope = scopeIsExplicit
      ? allSuiteFiles.where((f) => !expectedSuites.contains(f)).toList()
      : <String>[];
  if (requireAll && outOfScope.isNotEmpty) {
    errors.add(
      'This run was required to cover EVERY integration test file, but '
      '${outOfScope.length} file(s) were not part of its scope: '
      '${outOfScope.join(', ')}. A partial suite cannot satisfy the '
      'release gate.',
    );
  }

  // Files INSIDE the scope that produced no JSON reporter output (the
  // emulator died, the file was skipped, or the runner never got to it).
  // These are INTERRUPTED rows AND errors: the run was supposed to cover
  // them, so their absence is a failure of the run, not a detail.
  final presentSuites = integrationResults.map((r) => r.suite).toSet();
  final providedParts = integrationPath.isEmpty
      ? <String>[]
      : integrationPath
          .split(',')
          .map((p) => p.trim().split('/').last)
          .where((p) => p.isNotEmpty)
          .toSet();
  final interruptedSuites = <String>[];
  for (final suite in expectedSuites) {
    if (presentSuites.contains(suite)) continue;
    interruptedSuites.add(suite);
    final reason = providedParts.contains(suite.replaceFirst('.dart', '.json'))
        ? 'The runner reported no tests for this file.'
        : 'Not executed — the runner never produced a result for this file.';
    integrationResults.add(_TestResult('not executed', suite)
      ..status = 'pending'
      ..error = reason);
  }
  if (interruptedSuites.isNotEmpty) {
    errors.add(
      '${interruptedSuites.length} integration file(s) were in the run\'s scope '
      'but produced no test result: ${interruptedSuites.join(', ')}.',
    );
  }

  final failedIntegration = integrationResults.where((r) => r.status == 'failure').length;
  if (failedIntegration > 0) {
    errors.add('$failedIntegration integration test(s) failed.');
  }

  final screenshots = screenshotsDir.isEmpty
      ? <Map<String, String>>[]
      : _loadScreenshots(screenshotsDir);

  final screenshotsByName = <String, String>{};
  for (final s in screenshots) {
    screenshotsByName[s['name']!] = s['data']!;
  }

  int count(List<_TestResult> results, String status) =>
      results.where((r) => r.status == status).length;

  final allResults = [...unitResults, ...integrationResults];
  final passed = count(allResults, 'success');
  final failed = count(allResults, 'failure');
  final skipped = count(allResults, 'skipped');
  final interrupted = count(allResults, 'pending');
  final total = allResults.length;

  String renderRow(_TestResult test, {bool isIntegration = false}) {
    // A FAIL with no error and no stack trace is a host-side connection loss
    // (the emulator/adb died mid-test), not a Dart assertion — label it so it
    // is not mistaken for a test bug.
    final hostLost = test.status == 'failure' &&
        test.error == null &&
        test.stackTrace == null;
    final badge = switch (test.status) {
      'success' => '<span class="badge pass">PASS</span>',
      'skipped' => '<span class="badge skip">SKIP</span>',
      'pending' => '<span class="badge int">INTERRUPTED</span>',
      _ => hostLost
          ? '<span class="badge lost">HOST LOST</span>'
          : '<span class="badge fail">FAIL</span>',
    };
    final shotPrefix = test.status == 'failure' ? 'failure_' : 'result_';
    final shotName = '$shotPrefix${_sanitize(test.name)}.png';
    // Per-file fallback keyed on the part-file base name (suite URL minus its
    // `.dart` extension), e.g. failure_analytics_insights_test.png.
    final suiteBase = _sanitize(test.suite.replaceFirst(RegExp(r'\.dart$'), ''));
    var shotData = screenshotsByName[shotName];
    if (shotData == null && test.status == 'failure') {
      shotData = screenshotsByName['failure_$suiteBase.png'];
    }
    final lostHint = hostLost
        ? '<p class="empty">No error reported — the emulator/adb connection '
            'was lost, not a test assertion.</p>'
        : '';
    final errorBlock = (test.error == null && test.stackTrace == null)
        ? ''
        : '<details><summary>Error details</summary>'
            '<pre>${_escapeHtml(test.error ?? '')}\n'
            '${_escapeHtml(test.stackTrace ?? '')}</pre></details>';
    final shotBlock = shotData == null
        ? (test.status == 'failure' ? '<p class="empty">no screenshot</p>' : '')
        : '<details open><summary>'
            '${test.status == 'failure' ? 'Failure' : 'Result'} screenshot</summary>'
            '<img alt="$shotPrefix screenshot" '
            'src="data:image/png;base64,$shotData"></details>';
    return '<tr class="${test.status}">'
        '<td>$badge</td>'
        '<td class="suite">${_escapeHtml(test.suite)}</td>'
        '<td>${_escapeHtml(test.name)}</td>'
        '<td class="dur">${_fmtDuration(test.timeMs)}</td>'
        '<td>$lostHint$errorBlock$shotBlock</td>'
        '</tr>';
  }

  final errorBox = errors.isEmpty
      ? ''
      : '<div class="errors"><b>This report found '
          '${errors.length} problem(s) — the run is NOT clean:</b><ul>'
          '${errors.map((e) => '<li>${_escapeHtml(e)}</li>').join('')}'
          '</ul></div>';

  // The note has to match the verdict. When full coverage was REQUIRED, an
  // out-of-scope file is an ERROR, so the note must not also say "they are
  // not failures" — that would be the report arguing with itself.
  final scopeNote = outOfScope.isEmpty
      ? ''
      : requireAll
          ? '<p class="empty" style="color:#b91c1c;font-style:normal">'
              '<b>${outOfScope.length} file(s) in <code>integration_test/</code> '
              'were NOT executed</b>, and this run was required to cover every '
              'integration file. That is why this report is marked as having '
              'problems: ${_escapeHtml(outOfScope.join(', '))}.</p>'
          : '<p class="empty">${outOfScope.length} file(s) in '
              '<code>integration_test/</code> were <b>not part of this run</b> '
              'and were therefore not executed — they are not failures: '
              '${_escapeHtml(outOfScope.join(', '))}.</p>';

  final buffer = StringBuffer()
    ..writeln('<!DOCTYPE html>')
    ..writeln('<html lang="en"><head><meta charset="utf-8">')
    ..writeln('<meta name="viewport" content="width=device-width, initial-scale=1">')
    ..writeln('<title>WealthSync Test Report</title>')
    ..writeln('<style>'
        'body{font-family:-apple-system,Segoe UI,Roboto,Helvetica,Arial,sans-serif;'
        'margin:24px;color:#1f2937;background:#f9fafb}'
        'h1{font-size:22px}h2{font-size:18px;margin-top:28px}'
        '.summary{display:inline-block;padding:10px 16px;border-radius:8px;'
        'background:#fff;box-shadow:0 1px 3px rgba(0,0,0,.1)}'
        '.summary b{font-size:20px}.summary .g{color:#16a34a}'
        '.summary .r{color:#dc2626}.summary .y{color:#d97706}'
        '.summary .p{color:#7c3aed}'
        '.errors{background:#fef2f2;border-left:4px solid #dc2626;padding:12px 16px;'
        'border-radius:6px;margin:16px 0;color:#7f1d1d}'
        '.errors ul{margin:6px 0 0 18px}'
        'table{border-collapse:collapse;width:100%;background:#fff;'
        'box-shadow:0 1px 3px rgba(0,0,0,.1);border-radius:8px;overflow:hidden}'
        'th,td{padding:8px 10px;border-bottom:1px solid #e5e7eb;text-align:left;'
        'vertical-align:top}th{background:#f3f4f6;font-size:12px;text-transform:uppercase}'
        'tr.failure td{background:#fef2f2}tr.success td{background:#f0fdf4}'
        'tr.skipped td{background:#fefce8}tr.pending td{background:#f5f3ff}'
        '.badge{display:inline-block;padding:2px 8px;border-radius:9999px;'
        'color:#fff;font-size:12px;font-weight:600}'
        '.badge.pass{background:#16a34a}.badge.fail{background:#dc2626}'
        '.badge.skip{background:#d97706}.badge.int{background:#7c3aed}'
        '.badge.lost{background:#7f1d1d}'
        '.suite{font-family:ui-monospace,Menlo,monospace;font-size:12px;color:#6b7280}'
        '.dur{white-space:nowrap;color:#6b7280}'
        'details{margin-top:4px}summary{cursor:pointer;font-size:13px;'
        'color:#2563eb;font-weight:500}'
        'pre{white-space:pre-wrap;background:#111827;color:#f9fafb;padding:10px;'
        'border-radius:6px;font-size:12px;max-height:320px;overflow:auto}'
        'img{max-width:100%;border-radius:6px;border:1px solid #e5e7eb;margin-top:6px}'
        '.empty{color:#6b7280;font-style:italic}'
        '</style></head><body>')
    ..writeln('<h1>WealthSync Test Report</h1>')
    ..writeln(errorBox)
    ..writeln('<div class="summary">'
        '<b>$total</b> tests &mdash; '
        '<b class="g">$passed passed</b> &middot; '
        '<b class="r">$failed failed</b> &middot; '
        '<b class="y">$skipped skipped</b> &middot; '
        '<b class="p">$interrupted interrupted</b>'
        '</div>');

  if (integrationResults.isEmpty) {
    buffer.writeln('<p class="empty">No integration test results (missing '
        '--integration input).</p>');
  } else {
    buffer
      ..writeln('<h2>Integration Tests'
          ' (${count(integrationResults, 'success')}/'
          '${integrationResults.length} passed, '
          '${screenshots.length} screenshot(s))</h2>')
      ..writeln(scopeNote)
      ..writeln('<table><tr><th>Result</th><th>File</th><th>Test</th>'
          '<th>Time</th><th>Details</th></tr>');
    for (final t in integrationResults) {
      buffer.writeln(renderRow(t, isIntegration: true));
    }
    buffer.writeln('</table>');
  }

  if (unitResults.isEmpty) {
    buffer.writeln('<p class="empty">No unit/widget test results (missing '
        '--unit input).</p>');
  } else {
    buffer
      ..writeln('<h2>Unit &amp; Widget Tests'
          ' (${count(unitResults, 'success')}/${unitResults.length} passed)</h2>')
      ..writeln('<table><tr><th>Result</th><th>File</th><th>Test</th>'
          '<th>Time</th><th>Details</th></tr>');
    for (final t in unitResults) {
      buffer.writeln(renderRow(t));
    }
    buffer.writeln('</table>');
  }

  buffer
    ..writeln('<p class="empty">Generated by tool/generate_test_report.dart '
        'on ${DateTime.now().toIso8601String()}.</p>')
    ..writeln('</body></html>');

  return ReportOutcome(
    passed: passed,
    failed: failed,
    skipped: skipped,
    interrupted: interrupted,
    outOfScope: outOfScope,
    errors: errors,
    html: buffer.toString(),
  );
}

/// The process exit code for a report.
///
/// 1 when the report found a problem it cannot explain away, 0 otherwise.
///
/// This is the mapping that turns a bad report into a red CI job, so it is a
/// named function rather than an inline conditional: the rule "a report that
/// found a problem must not exit 0" is worth a test of its own, and it used
/// to not exist at all — the generator always exited 0, so an interrupted
/// integration file could not fail the build.
int exitCodeFor(ReportOutcome outcome) => outcome.hasErrors ? 1 : 0;

Future<void> main(List<String> args) async {
  String argValue(String flag) {
    final prefix = '$flag=';
    for (final a in args) {
      if (a.startsWith(prefix)) return a.substring(prefix.length);
    }
    return '';
  }

  final unitPath = argValue('--unit');
  final integrationPath = argValue('--integration');
  final screenshotsDir = argValue('--screenshots');
  final outPath = argValue('--out');
  final selectedPath = argValue('--selected');
  // `--require-all` is the release-gate mode: this run MUST have covered every
  // integration test file. A file that exists but was not in the scope is then
  // an error, not a note. CI always passes it, so a subset run can never
  // produce a green report again.
  final requireAll = args.contains('--require-all');

  final outcome = await buildReport(
    unitPath: unitPath,
    integrationPath: integrationPath,
    screenshotsDir: screenshotsDir,
    selectedPath: selectedPath,
    requireAll: requireAll,
  );

  final out = File(outPath.isEmpty ? 'build/report/report.html' : outPath);
  out.parent.createSync(recursive: true);
  await out.writeAsString(outcome.html);
  stdout.writeln('Report written to ${out.path} '
      '(${outcome.passed + outcome.failed + outcome.skipped + outcome.interrupted} tests, '
      '${outcome.interrupted} interrupted, ${outcome.outOfScope.length} not in scope)');

  for (final e in outcome.errors) {
    stderr.writeln('ERROR: $e');
  }
  // A report that found a problem must not exit 0: the caller (the CI job)
  // has to go red, or the problem is invisible.
  exitCode = exitCodeFor(outcome);
}
