import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import '../tool/generate_test_report.dart' as report;

/// Contract for the E2E test report and its scope manifest.
///
/// The report is the last artefact a human (or an agent) reads before
/// trusting a release, so its own failure modes need tests. It used to lie
/// in two ways, and they compounded:
///
///   1. **False red.** It assumed the run covered EVERY file in
///      `integration_test/`. The master-push release gate runs a four-file
///      subset, so the other 22 files were rendered as `INTERRUPTED / not
///      executed` — as if the run had 22 unexplained holes.
///   2. **Missed error.** Those INTERRUPTED rows were counted by NOTHING:
///      the summary read "0 failed, 0 skipped" and the tool exited 0. A file
///      that WAS selected but produced no result at all was invisible to the
///      verdict, so a green report could sit on top of a run that never
///      executed what it claimed to.
///
/// The fix is a scope manifest: the runner records the files it was asked to
/// cover, and the report distinguishes "not in this run" from "in this run
/// and never executed" — the latter being an error that fails the tool, and
/// through it the CI job.
void main() {
  late Directory workDir;

  setUp(() {
    workDir = Directory.systemTemp.createTempSync('ws_report_test_');
  });

  tearDown(() {
    if (workDir.existsSync()) {
      workDir.deleteSync(recursive: true);
    }
  });

  /// Creates `<workDir>/integration_test/<name>` so the generator can see the
  /// full set of files the project has.
  void addTestFile(String name) {
    final dir = Directory('${workDir.path}/integration_test')
      ..createSync(recursive: true);
    File('${dir.path}/$name').writeAsStringSync('// $name\n');
  }

  /// Writes a JSON reporter file with a single passing test.
  void addPassingPart(String name) {
    final dir = Directory('${workDir.path}/parts')
      ..createSync(recursive: true);
    File('${dir.path}/$name.json').writeAsStringSync(
      '{"type":"testStart","test":{"id":1,"name":"a passing test",'
      '"url":"file:///framework/integration_test.dart"}}\n'
      '{"type":"testDone","testID":1,"result":"success","hidden":false,'
      '"time":12}\n',
    );
  }

  /// Writes the scope manifest the runner would have written.
  void writeScope(List<String> names) {
    File('${workDir.path}/selected_files.txt')
        .writeAsStringSync('${names.join('\n')}\n');
  }

  Future<report.ReportOutcome> run({
    List<String> scope = const [],
    List<String> parts = const [],
    String? scopePath,
    bool withUnit = true,
    String? unitPath,
    bool requireAll = false,
  }) async {
    if (withUnit) {
      addPassingPart('unit');
    }
    // The generator reads the scope from the manifest on disk, so the helper
    // writes it from the `scope` argument — otherwise the two can drift and
    // the test silently measures the wrong thing.
    if (scopePath == null) {
      writeScope(scope);
    }
    return report.buildReport(
      unitPath: unitPath ??
          (withUnit ? '${workDir.path}/parts/unit.json' : ''),
      integrationPath: parts
          .map((p) => '${workDir.path}/parts/$p.json')
          .join(','),
      screenshotsDir: '',
      selectedPath:
          scopePath ?? '${workDir.path}/selected_files.txt',
      integrationTestDir: '${workDir.path}/integration_test',
      requireAll: requireAll,
    );
  }

  group('the scope manifest script', () {
    String scriptPath() => File.fromUri(
          Uri.file('${Directory.current.path}/tool/write_e2e_scope_manifest.sh'),
        ).absolute.path;

    ProcessResult write(String outFile, List<String> files) =>
        Process.runSync('bash', [scriptPath(), outFile, ...files]);

    test('writes one file name per line', () {
      // The script was born from a bug a source-grep test would never have
      // caught: the first version built the manifest with
      // `printf '%s\n' $TEST_FILES`, which applies the format ONCE to the
      // whole space-joined list and therefore writes ONE line
      // ("a_test.dart b_test.dart") instead of two. Every suite then looked
      // interrupted and every push went red — while the file still looked
      // like a perfectly ordinary manifest on disk.
      final out = '${workDir.path}/selected_files.txt';
      final result = write(out, [
        'integration_test/a_test.dart',
        'integration_test/b_test.dart',
      ]);

      expect(result.exitCode, 0, reason: '${result.stderr}');
      final lines = File(out).readAsLinesSync();
      expect(
        lines,
        ['a_test.dart', 'b_test.dart'],
        reason:
            'Each file must be its own line. A joined string on one line '
            'matches no suite, so every file looks interrupted.',
      );
    });

    test('strips the integration_test prefix', () {
      final out = '${workDir.path}/selected_files.txt';
      write(out, ['integration_test/weird_name_test.dart']);

      expect(File(out).readAsLinesSync(), ['weird_name_test.dart']);
    });

    test('writes a sorted, stable manifest', () {
      final out = '${workDir.path}/selected_files.txt';
      write(out, [
        'integration_test/z_test.dart',
        'integration_test/a_test.dart',
        'integration_test/m_test.dart',
      ]);

      expect(File(out).readAsLinesSync(), [
        'a_test.dart',
        'm_test.dart',
        'z_test.dart',
      ]);
    });

    test('an empty file list produces an empty manifest, not a blank line',
        () {
      final out = '${workDir.path}/selected_files.txt';
      final result = write(out, const []);

      expect(result.exitCode, 0, reason: '${result.stderr}');
      expect(
        File(out).readAsLinesSync().where((l) => l.trim().isNotEmpty),
        isEmpty,
        reason: 'A blank line would be an empty scope entry.',
      );
    });

    test('the manifest the script writes is readable by the report', () async {
      // The two halves have to agree: the script writes the scope, the
      // generator reads it. If either side changed its name format, the
      // generator would find no matching suite and fail every run.
      addTestFile('a_test.dart');
      addTestFile('b_test.dart');
      addPassingPart('a_test');
      addPassingPart('b_test');

      final out = '${workDir.path}/selected_files.txt';
      write(out, [
        'integration_test/a_test.dart',
        'integration_test/b_test.dart',
      ]);

      final outcome = await report.buildReport(
        unitPath: '',
        integrationPath: [
          '${workDir.path}/parts/a_test.json',
          '${workDir.path}/parts/b_test.json',
        ].join(','),
        screenshotsDir: '',
        selectedPath: out,
        integrationTestDir: '${workDir.path}/integration_test',
      );

      expect(outcome.interrupted, 0, reason: '${outcome.errors}');
      expect(outcome.hasErrors, isFalse, reason: '${outcome.errors}');
    });
  });

  group('scope', () {
    test('a file that was NOT selected is not reported as interrupted', () async {
      // The exact shape of the master-push release gate: four files in scope,
      // twenty-two other files in the directory that the run never touched.
      addTestFile('a_test.dart');
      addTestFile('b_test.dart');
      addTestFile('c_test.dart');
      writeScope(['a_test.dart', 'b_test.dart']);
      addPassingPart('a_test');
      addPassingPart('b_test');

      final outcome = await run(
        scope: ['a_test.dart', 'b_test.dart'],
        parts: ['a_test', 'b_test'],
      );

      expect(
        outcome.interrupted,
        0,
        reason: 'Every file in scope produced a result.',
      );
      expect(
        outcome.outOfScope,
        contains('c_test.dart'),
        reason:
            'The unselected file must be reported as out of scope, not as an '
            'interrupted file — that was the false red.',
      );
      expect(
        outcome.html,
        isNot(contains('INTERRUPTED')),
        reason: 'No INTERRUPTED row may be rendered for an out-of-scope file.',
      );
      expect(
        outcome.html,
        contains('not part of this run'),
        reason: 'The report must say where the unselected files went.',
      );
      expect(outcome.hasErrors, isFalse);
    });

    test('a file that WAS selected but produced no result is an error',
        () async {
      addTestFile('a_test.dart');
      addTestFile('b_test.dart');
      writeScope(['a_test.dart', 'b_test.dart']);
      addPassingPart('a_test');

      final outcome = await run(
        scope: ['a_test.dart', 'b_test.dart'],
        parts: ['a_test'],
      );

      expect(
        outcome.interrupted,
        1,
        reason: 'b_test.dart was in scope and produced nothing — that is an '
            'interruption, not a detail.',
      );
      expect(
        outcome.errors,
        isNotEmpty,
        reason:
            'The interrupted file must be reported as an error, or the run '
            'that never executed it can still be called green.',
      );
      expect(outcome.html, contains('INTERRUPTED'));
      expect(outcome.html, contains('b_test.dart'));
    });

    test('the interrupted count is visible in the summary', () async {
      // The summary used to count success/failure/skipped only, so a report
      // full of INTERRUPTED rows still read "0 failed, 0 skipped".
      addTestFile('a_test.dart');
      writeScope(['a_test.dart']);

      final outcome = await run(scope: ['a_test.dart'], parts: const []);

      expect(outcome.html, contains('1 interrupted'));
      expect(
        outcome.html,
        contains('problem(s)'),
        reason: 'The report must carry the error box, not only the exit code.',
      );
    });

    test('a part file that exists but reports no tests is an error', () async {
      // Distinct from "no part file at all": the runner ran the file and the
      // reporter produced nothing. That is a broken run, not a skipped file.
      addTestFile('a_test.dart');
      writeScope(['a_test.dart']);
      Directory('${workDir.path}/parts').createSync(recursive: true);
      File('${workDir.path}/parts/a_test.json').writeAsStringSync('');

      final outcome = await run(scope: ['a_test.dart'], parts: ['a_test']);

      expect(outcome.interrupted, 1);
      expect(outcome.errors, isNotEmpty);
      expect(
        outcome.html,
        contains('The runner reported no tests for this file.'),
      );
    });

    test('a missing scope manifest is an error, not a silent full-suite guess',
        () async {
      addTestFile('a_test.dart');
      addPassingPart('a_test');

      final outcome = await run(
        scopePath: '${workDir.path}/does_not_exist.txt',
        parts: ['a_test'],
      );

      expect(
        outcome.errors,
        isNotEmpty,
        reason:
            'A missing manifest means the runner never got as far as writing '
            'its scope — the report must not quietly assume the full suite '
            'was covered.',
      );
    });

    test('a missing unit results file is an error', () async {
      // The unit report arrives as an artifact from the `test` job. If the
      // download silently produced nothing, the report used to render an
      // empty "No unit/widget test results" note and still exit 0.
      addTestFile('a_test.dart');
      writeScope(['a_test.dart']);
      addPassingPart('a_test');

      final outcome = await run(
        scope: ['a_test.dart'],
        parts: ['a_test'],
        unitPath: '${workDir.path}/parts/never_written.json',
      );

      expect(
        outcome.errors,
        isNotEmpty,
        reason:
            'A --unit path that points at a missing file is a missing result, '
            'not "no unit input". The report must not render an empty unit '
            'section and exit 0.',
      );
    });

    test('a failing integration test is an error', () async {
      addTestFile('a_test.dart');
      writeScope(['a_test.dart']);
      Directory('${workDir.path}/parts').createSync(recursive: true);
      File('${workDir.path}/parts/a_test.json').writeAsStringSync(
        '{"type":"testStart","test":{"id":1,"name":"a failing test",'
        '"url":"file:///framework/integration_test.dart"}}\n'
        '{"type":"error","testID":1,"error":"boom"}\n'
        '{"type":"testDone","testID":1,"result":"failure","hidden":false,'
        '"time":12}\n',
      );

      final outcome = await run(scope: ['a_test.dart'], parts: ['a_test']);

      expect(outcome.failed, 1);
      expect(outcome.errors, isNotEmpty);
    });

    test('a clean run has no errors and no interrupted files', () async {
      addTestFile('a_test.dart');
      writeScope(['a_test.dart']);
      addPassingPart('a_test');

      final outcome = await run(scope: ['a_test.dart'], parts: ['a_test']);

      expect(outcome.hasErrors, isFalse);
      expect(outcome.interrupted, 0);
      expect(outcome.passed, greaterThan(0));
    });

    group('require-all', () {
      // The release gate is EVERY integration test file. The scope manifest
      // made a subset run LOOK legitimate ("22 files were not part of this
      // run"), which is how 22 of 26 files could go unexecuted on a push
      // while the report called the run green.
      //
      // `--require-all` is the backstop: if a filter ever came back, the
      // files it excluded become an ERROR and the job goes red instead of
      // publishing a partial run.

      test('an out-of-scope file is an ERROR, not a note', () async {
        addTestFile('a_test.dart');
        addTestFile('b_test.dart');
        addTestFile('c_test.dart');
        writeScope(['a_test.dart', 'b_test.dart']);
        addPassingPart('a_test');
        addPassingPart('b_test');

        final outcome = await run(
          scope: ['a_test.dart', 'b_test.dart'],
          parts: ['a_test', 'b_test'],
          requireAll: true,
        );

        expect(
          outcome.errors,
          isNotEmpty,
          reason:
              'A run that was required to cover every integration file but '
              'left one out is not a green run — it is a partial one, and a '
              'partial run cannot satisfy a release gate.',
        );
        expect(
          report.exitCodeFor(outcome),
          isNot(0),
          reason: 'A partial run must fail the process, and so the job.',
        );
        expect(outcome.outOfScope, contains('c_test.dart'));
      });

      test('the report does not call an uncovered file "not a failure"', () async {
        addTestFile('a_test.dart');
        addTestFile('b_test.dart');
        writeScope(['a_test.dart']);
        addPassingPart('a_test');

        final outcome = await run(
          scope: ['a_test.dart'],
          parts: ['a_test'],
          requireAll: true,
        );

        expect(
          outcome.html,
          isNot(contains('they are not failures')),
          reason:
              'The note must not contradict the verdict. A file that was '
              'required and did not run is an error, and the report must not '
              'argue with itself.',
        );
        expect(outcome.html, contains('NOT executed'));
      });

      test('a full-coverage run is clean', () async {
        addTestFile('a_test.dart');
        addTestFile('b_test.dart');
        writeScope(['a_test.dart', 'b_test.dart']);
        addPassingPart('a_test');
        addPassingPart('b_test');

        final outcome = await run(
          scope: ['a_test.dart', 'b_test.dart'],
          parts: ['a_test', 'b_test'],
          requireAll: true,
        );

        expect(
          outcome.hasErrors,
          isFalse,
          reason: '${outcome.errors}',
        );
        expect(outcome.outOfScope, isEmpty);
        expect(report.exitCodeFor(outcome), 0);
      });

      test('without the flag an out-of-scope file is only a note', () async {
        // A local subset run is a legitimate thing to do — it is only a
        // release-gate run that must be complete.
        addTestFile('a_test.dart');
        addTestFile('b_test.dart');
        writeScope(['a_test.dart']);
        addPassingPart('a_test');

        final outcome = await run(
          scope: ['a_test.dart'],
          parts: ['a_test'],
        );

        expect(outcome.hasErrors, isFalse);
        expect(outcome.outOfScope, contains('b_test.dart'));
        expect(outcome.html, contains('not part of this run'));
      });
    });

    test('a report with a problem exits non-zero, and a clean one exits 0',
        () async {
      // The exit code is what turns a bad report into a red CI job. It used
      // not to exist: the generator always exited 0, so an interrupted
      // integration file could never block a release.
      addTestFile('a_test.dart');
      addTestFile('b_test.dart');
      writeScope(['a_test.dart', 'b_test.dart']);
      addPassingPart('a_test');

      final bad = await run(
        scope: ['a_test.dart', 'b_test.dart'],
        parts: ['a_test'],
      );
      expect(
        report.exitCodeFor(bad),
        isNot(0),
        reason: 'An interrupted in-scope file must fail the process.',
      );

      final good = await run(
        scope: ['a_test.dart'],
        parts: ['a_test'],
      );
      expect(report.exitCodeFor(good), 0);
    });

    test('the HTML is escaped, so an error message cannot break the report',
        () async {
      addTestFile('a_test.dart');
      writeScope(['a_test.dart']);
      Directory('${workDir.path}/parts').createSync(recursive: true);
      File('${workDir.path}/parts/a_test.json').writeAsStringSync(
        '{"type":"testStart","test":{"id":1,"name":"<script>alert(1)</script>",'
        '"url":"file:///framework/integration_test.dart"}}\n'
        '{"type":"testDone","testID":1,"result":"success","hidden":false,'
        '"time":12}\n',
      );

      final outcome = await run(scope: ['a_test.dart'], parts: ['a_test']);

      expect(
        outcome.html,
        isNot(contains('<script>alert(1)</script>')),
        reason: 'A test name must not be able to inject markup into the report.',
      );
      expect(
        outcome.html,
        contains('&lt;script&gt;'),
        reason: 'The escaped form must be what reaches the HTML.',
      );
    });
  });
}
