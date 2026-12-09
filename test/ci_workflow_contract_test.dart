import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// Whether the workflow has an ACTIVE `schedule:` trigger.
///
/// The `on:` block is sliced out and the trigger is matched structurally, at
/// the top level of that block. Grepping the whole file for `cron:` is not
/// enough: the disabled nightly trigger is kept as a comment, and a comment
/// matches any grep.
bool hasActiveScheduleTrigger(String workflow) {
  final onBlock = workflow.split('\non:\n')[1].split('\njobs:\n')[0];
  return RegExp(r'^  schedule:', multiLine: true).hasMatch(onBlock);
}

/// The body of the function whose declaration starts with [signature].
///
/// Brace-matched, so the assertion sees exactly the function's own code —
/// not the rest of the file. A whole-file substring check is too coarse:
/// the same expression can be legitimate in a different function (the nav
/// bar's own "is it back on screen?" check) and broken in the one under
/// test.
String _functionBody(String source, String signature) {
  final start = source.indexOf(signature);
  if (start < 0) return '';
  // Skip the parameter list: its `{ ... }` is a named-parameter block, not
  // the body.
  var i = source.indexOf('(', start);
  if (i < 0) return '';
  var parens = 0;
  for (; i < source.length; i++) {
    if (source[i] == '(') parens++;
    if (source[i] == ')') {
      parens--;
      if (parens == 0) break;
    }
  }
  var depth = 0;
  var seenOpening = false;
  for (var j = i; j < source.length; j++) {
    final c = source[j];
    if (c == '{') {
      depth++;
      seenOpening = true;
    } else if (c == '}') {
      depth--;
      if (seenOpening && depth == 0) {
        return source.substring(start, j + 1);
      }
    }
  }
  return source.substring(start);
}

/// Contract test for `.github/workflows/flutter_build.yml`.
///
/// The CI pipeline is the only place several invariants are enforced (release
/// signing, the single universal APK, the R8 launch smoke test, rules
/// validation, least-privilege tokens). A refactor that drops a `needs:` edge
/// or re-widens `permissions` fails silently — the workflow still runs, it just
/// stops protecting anything. This test pins the structure so a regression is a
/// red unit test instead of a bad release.
///
/// It asserts workflow *shape*, not YAML semantics: the file is read as text and
/// sliced by job (2-space indent). Keep job keys at two spaces.
void main() {
  final workflowFile = File('.github/workflows/flutter_build.yml');
  late String workflow;
  late List<String> jobNames;

  /// Returns the lines of one job, from `  <job>:` up to the next 2-space key.
  String job(String name) {
    final lines = workflow.split('\n');
    final start = lines.indexOf('  $name:');
    expect(start, isNot(-1), reason: 'job "$name" is missing');
    final buffer = <String>[];
    for (var i = start; i < lines.length; i++) {
      final line = lines[i];
      final isNextJob =
          i > start && RegExp(r'^  [A-Za-z0-9_-]+:$').hasMatch(line);
      final isTopLevel = i > start && RegExp(r'^[A-Za-z]').hasMatch(line);
      if (isNextJob || isTopLevel) break;
      buffer.add(line);
    }
    return buffer.join('\n');
  }

  /// The body of one job with COMMENT LINES removed.
  ///
  /// A source-grep assertion is satisfied by a comment that merely MENTIONS
  /// the thing. That is not a theoretical concern: the `--require-all`
  /// assertion stayed green while the flag was removed from the run command,
  /// because the comment above the step still said `--require-all`. A
  /// mutation check caught it — which is exactly what a mutation check is
  /// for.
  ///
  /// Structural assertions must run against the CODE. Every assertion about
  /// what the workflow DOES uses this; assertions about what it SAYS use the
  /// raw text.
  String codeOf(String name) => job(name)
      .split('\n')
      .where((line) => !line.trimLeft().startsWith('#'))
      .join('\n');

  /// The whole workflow with COMMENT LINES removed.
  String workflowCode() => workflow
      .split('\n')
      .where((line) => !line.trimLeft().startsWith('#'))
      .join('\n');

  /// The job-level `if:` expression of one job.
  ///
  /// The job's own gate is indented by four spaces; a step-level `if:` is
  /// indented deeper, so the indentation separates the two. Matching the
  /// whole job body instead would let a step's condition stand in for the
  /// job's gate — which is how a disabled E2E job could look enabled.
  String jobIf(String name) {
    final line = job(name)
        .split('\n')
        .firstWhere(
          (line) => line.startsWith('    if: '),
          orElse: () => '',
        );
    return line;
  }

  setUpAll(() {
    expect(workflowFile.existsSync(), isTrue);
    workflow = workflowFile.readAsStringSync();
    jobNames = RegExp(
      r'^  ([A-Za-z0-9_-]+):$',
      multiLine: true,
    ).allMatches(workflow).map((m) => m.group(1)!).toList();
  });

  group('jobs', () {
    test('all pipeline stages exist', () {
      expect(
        jobNames,
        containsAll(<String>[
          'test',
          'rules',
          'mutation_check',
          'integration_test',
          'deploy_firebase',
          'build',
          'android_smoke',
          'release',
          'build_web',
        ]),
      );
    });

    test('the mutation check is a CI gate, not a local-only ritual', () {
      // The mutation check is the only step that audits the TEST SUITE rather
      // than the app: it breaks one behaviour at a time and proves the test
      // that pins it fails. It was a local script nobody could forget to run,
      // so the guarantee lived only in the operating manual.
      final mutation = job('mutation_check');
      expect(
        mutation,
        isNotEmpty,
        reason: 'the mutation_check job must exist',
      );
      expect(
        codeOf('mutation_check'),
        contains('bash tool/mutation_check.sh'),
        reason: 'the mutation check must actually run in CI.',
      );
      expect(
        jobIf('mutation_check'),
        isNot(contains("github.event_name == 'pull_request'")),
        reason:
            'The mutation check must not be excluded from pull requests — a PR '
            'that weakens a test is caught before the merge, not after it.',
      );
      expect(
        codeOf('mutation_check'),
        contains('timeout-minutes:'),
        reason: 'the mutation check needs a bounded timeout.',
      );

      // It has to be able to BLOCK a release, or it is just another report.
      for (final name in ['build', 'release', 'build_web']) {
        expect(
          jobIf(name),
          contains("needs.mutation_check.result == 'success'"),
          reason:
              '$name must require a green mutation check. A vacuous test is a '
              'broken test, and it must block a release like any other.',
        );
        expect(
          job(name),
          contains('mutation_check'),
          reason: '$name must list the mutation check in its needs.',
        );
      }
    });

    test('the release only publishes after the APK smoke test passed', () {
      final release = job('release');
      expect(RegExp(r'needs: \[[^\]]*build[^\]]*\]').hasMatch(release), isTrue);
      expect(release, contains('android_smoke'));
      expect(
        release,
        contains('needs.android_smoke.result == \'success\''),
        reason: 'A skipped or failed smoke test must block publishing.',
      );
    });

    test(
      'the version metadata is committed before the release is published',
      () {
        // Publishing is the one irreversible, user-visible step, so it goes
        // last. It used to run FIRST: a failed version commit (a rejected
        // push, a rebase that did not apply) left a PUBLIC release published
        // while `master` still carried the previous pubspec.yaml and
        // app_version.json — so the referral links and the background update
        // check kept pointing at the older version while the new APK was
        // already downloadable.
        final release = job('release');
        final commit = release.indexOf('- name: Commit version bump');
        final publish = release.indexOf('- name: Create GitHub release');
        expect(commit, isNot(-1), reason: 'the version commit step is missing');
        expect(publish, isNot(-1), reason: 'the release step is missing');
        expect(
          commit,
          lessThan(publish),
          reason:
              'the version metadata must be committed before the release is '
              'published, so a failed commit publishes nothing',
        );
      },
    );

    test('the version commit survives a concurrent master push', () {
      // Several master pushes in a row start several release jobs, and they
      // all bump the SAME two lines (pubspec.yaml's `version:` and
      // app_version.json). The old step rebased its already-created commit
      // onto the new master with `git pull --rebase`, and since both commits
      // touch those two lines the rebase ALWAYS conflicted:
      //   CONFLICT (content): Merge conflict in app_version.json
      //   CONFLICT (content): Merge conflict in pubspec.yaml
      //   error: could not apply af92f96... CI: Release 2.0.302
      // `set -euo pipefail` then killed the step and the release was lost with
      // nothing published. The commit must be REBUILT on the latest master
      // instead of rebased.
      final release = job('release');
      // The name of the old command is quoted in the step's own comment (it
      // must be, or nobody learns why the step changed), so the check looks at
      // the executable lines only.
      final releaseCode = release
          .split('\n')
          .where((line) => !line.trimLeft().startsWith('#'))
          .join('\n');
      expect(
        releaseCode.contains('git pull --rebase'),
        isFalse,
        reason:
            'The version commit must not be rebased: it always conflicts with '
            'a concurrent release job and loses the release.',
      );
      expect(
        releaseCode.contains('git reset --hard origin/master'),
        isTrue,
        reason:
            'The version commit must be rebuilt on the latest master so it '
            'contains the version bump and nothing else.',
      );
      expect(
        releaseCode.contains('git fetch origin master'),
        isTrue,
        reason: 'The rebuild needs the latest master before it resets onto it.',
      );
    });

    test('a stale release is never published after a newer one', () {
      // The app reads the authoritative version from the GitHub
      // `releases/latest` redirect, so publishing an OLDER version after a
      // newer one would offer every user the older build. When master
      // already carries a newer version, the older job must skip the publish.
      final release = job('release');
      expect(
        release.contains('SKIP_STALE_RELEASE'),
        isTrue,
        reason:
            'The release job must detect that master already carries a newer '
            'version and skip publishing the stale one.',
      );
      final publish = release.indexOf('- name: Create GitHub release');
      expect(publish, isNot(-1));
      final publishStep = release.substring(publish);
      expect(
        publishStep,
        contains("env.SKIP_STALE_RELEASE != 'true'"),
        reason:
            'The publish step must be guarded by the stale-version check, or a '
            'stale release still ships.',
      );
    });

    test('the Android build is gated on unit + rules + E2E status', () {
      final build = job('build');
      expect(build, contains('needs.test.result == \'success\''));
      expect(build, contains('needs.rules.result == \'success\''));
      expect(
        build,
        contains('needs.integration_test.result == \'success\''),
        reason: 'The E2E suite must be able to block the release.',
      );
      expect(
        build,
        isNot(contains('needs.integration_test.result == \'skipped\'')),
        reason:
            'A skipped E2E run must NOT count as a pass. The job runs on every '
            'master push, so "skipped" can only mean it never ran — and a '
            'release that never ran the suite is exactly what the gate '
            'exists to prevent.',
      );
    });

    test('no publishing job can run without a green E2E run', () {
      // The gate lives in three places on purpose: `build` produces the
      // artifact, `release` publishes it, `build_web` deploys the web build.
      // Each one has to be independently strict — a single lax one is enough
      // to publish an untested build.
      for (final name in ['build', 'release', 'build_web']) {
        final gate = jobIf(name);
        expect(
          gate,
          contains("needs.integration_test.result == 'success'"),
          reason:
              '$name must require a SUCCESSFUL E2E run. It used to accept '
              '"skipped" as well, which is how a release published with no '
              'end-to-end coverage at all.',
        );
        expect(
          gate,
          isNot(contains("needs.integration_test.result == 'skipped'")),
          reason: '$name must not treat a skipped E2E run as a pass.',
        );
        expect(
          job(name),
          contains('integration_test'),
          reason: '$name must list the E2E job in its needs.',
        );
      }
    });

    test('every publishing job also requires the unit and rules suites', () {
      // The E2E gate was strict everywhere, but the RULES gate was not: the
      // web deploy listed only `test` and `integration_test` in its needs.
      // The web app talks to the same Firestore project as the Android app,
      // so a rules regression is just as much a web regression — and the
      // emulator rules suite is what proves the rules actually enforce owner
      // isolation. A web deploy that skipped it could ship against rules
      // nobody had validated.
      for (final name in ['build', 'release', 'build_web']) {
        final gate = jobIf(name);
        expect(
          gate,
          contains("needs.test.result == 'success'"),
          reason: '$name must require a green unit/widget suite.',
        );
        expect(
          gate,
          contains("needs.rules.result == 'success'"),
          reason:
              '$name must require the Firestore/Storage rules suite. The web '
              'deploy did not, so rules could break without blocking a '
              'deploy.',
        );
        expect(
          gate,
          isNot(contains("needs.rules.result == 'skipped'")),
          reason: '$name must not treat a skipped rules suite as a pass.',
        );
        expect(
          job(name),
          contains('rules'),
          reason: '$name must list the rules job in its needs.',
        );
      }
    });

    test('no publishing job can run on a skipped suite', () {
      // Every suite that gates a publish must fail closed. A 'skipped'
      // result means the suite never ran, and a release that never ran a
      // suite is exactly what these gates exist to prevent.
      for (final name in ['build', 'release', 'build_web']) {
        final gate = jobIf(name);
        for (final suite in [
          'test',
          'rules',
          'mutation_check',
          'integration_test',
        ]) {
          expect(
            gate,
            contains("needs.$suite.result == 'success'"),
            reason: '$name must require $suite to have SUCCEEDED.',
          );
          expect(
            gate,
            isNot(contains("needs.$suite.result == 'skipped'")),
            reason:
                '$name must not treat a skipped $suite run as a pass. A '
                'skipped result means the suite never ran.',
          );
        }
      }
    });

    test('the nightly schedule is ENABLED and never publishes', () {
      // The schedule trigger used to be DISABLED (the block was commented
      // out). The old guard grepped the whole file for `cron:`, which matched
      // the COMMENT that documents the disabled block, so the test stayed
      // green while no nightly run existed at all.
      //
      // It is now detected structurally and it is REQUIRED: the whole point
      // is that every step runs by default, not only when a human remembers
      // to press a dispatch button. A disabled nightly means the suite only
      // runs when somebody pushes — and a push is not a schedule.
      expect(
        hasActiveScheduleTrigger(workflow),
        isTrue,
        reason:
            'The nightly schedule must be an ACTIVE trigger. It was disabled, '
            'which left the full suite reachable only through a manual '
            'dispatch.',
      );
      expect(
        RegExp(r'^\s*-\s*cron:', multiLine: true).hasMatch(workflowCode()),
        isTrue,
        reason: 'an active schedule trigger must carry a cron expression',
      );

      // The nightly must still never publish. It re-validates master; it
      // does not ship anything.
      for (final publishJob in ['build', 'release', 'build_web']) {
        expect(
          job(publishJob),
          contains("github.event_name != 'schedule'"),
          reason: '$publishJob must not run on the nightly schedule.',
        );
      }
    });

    test('a nightly run cannot race a push run over the shared accounts', () {
      // The E2E suite wipes the shared disposable accounts before every file.
      // Two overlapping runs would wipe each other's data mid-test, which
      // turns one flaky wipe into a red release gate — the reason the nightly
      // used to be left disabled.
      //
      // The fix is concurrency, not a disabled trigger. A `schedule` event's
      // `github.ref` is the default branch (`refs/heads/master`), so the
      // nightly lands in the SAME workflow-level concurrency group as a
      // master push and the two are serialised.
      expect(
        workflowCode(),
        contains('group: \${{ github.workflow }}-\${{ github.ref }}'),
        reason:
            'The concurrency group must be keyed on the ref. A schedule event '
            'uses the default branch, so keying on the ref puts the nightly '
            'and a push in the same group and serialises them.',
      );
      expect(
        workflowCode(),
        contains(
          'cancel-in-progress: \${{ github.event_name == \'pull_request\' }}',
        ),
        reason:
            'Master runs must not be cancelled — a run that is already '
            'publishing a release has to be allowed to finish, or a tag can '
            'be left without its version commit.',
      );

      // And the E2E job itself carries an account-scoped backstop, which also
      // covers a dispatch on a ref other than master.
      final integrationCode = codeOf('integration_test');
      expect(
        integrationCode,
        contains('group: e2e-shared-test-accounts'),
        reason:
            'The E2E job must have its own concurrency group keyed to the '
            'shared accounts, so two E2E runs can never overlap however they '
            'were triggered.',
      );
      expect(
        integrationCode,
        contains('cancel-in-progress: false'),
        reason:
            'The account-scoped group must never cancel a running E2E job — '
            'that would abort a suite mid-wipe.',
      );
    });

    test('the integration suite runs through the canonical runner', () {
      final integration = job('integration_test');
      expect(
        integration,
        contains('script: bash tool/run_integration_tests.sh'),
        reason:
            'The emulator action executes `script:` one line at a time; a '
            'multi-line script silently only runs its first line.',
      );
      expect(File('tool/run_integration_tests.sh').existsSync(), isTrue);
    });

    test('a master push gates the release on the FULL E2E suite', () {
      // The JOB-LEVEL gate, not the whole job body: the `E2E_FILES` env
      // expression also mentions `github.event_name == 'push'`, so a
      // whole-body check was satisfied even while the job itself was
      // dispatch-only — the exact false-green this test exists to prevent.
      expect(
        jobIf('integration_test'),
        contains("github.event_name == 'push'"),
        reason:
            'Every master push must be driven end-to-end before its APK '
            'can publish; a nightly-only suite lets a release ship untested.',
      );
      expect(
        jobIf('integration_test'),
        contains("github.event_name == 'schedule'"),
        reason:
            'The nightly schedule must run the suite too. It used to be '
            'commented out, which meant the only way to run the full suite '
            'was for a human to press the dispatch button.',
      );

      // THE FULL SUITE, EVERY TIME.
      //
      // The push path used to select four "release-critical" files and leave
      // the other 22 to a manual dispatch. That is 22 of 26 files never run
      // on a push — a regression in any of them could reach a release, and
      // the report called the run green while saying the other 22 were "not
      // part of this run".
      //
      // The filter must be GONE from CI. It is still honoured by the runner
      // for a local subset run, so its absence here is the thing that matters.
      expect(
        codeOf('integration_test'),
        isNot(contains('E2E_FILES:')),
        reason:
            'CI must not narrow the E2E suite to a subset. The release gate '
            'is EVERY integration test file; a filter here means 22 files '
            'never run on a push.',
      );
      expect(
        codeOf('integration_test'),
        isNot(contains('settings_test.dart')),
        reason:
            'No hard-coded subset may creep back into the workflow. Every '
            'file in integration_test/ is part of the gate.',
      );

      // The report is the backstop: if a filter ever came back, the files it
      // excluded would fail the report and the job would go red instead of
      // publishing a partial run.
      //
      // Asserted against the CODE, not the raw text: the comment above the
      // step names `--require-all`, so a plain `contains` stays green even
      // when the flag is gone from the command.
      final reportStep = codeOf('integration_test')
          .split('\n')
          .firstWhere(
            (line) => line.contains('dart run tool/generate_test_report.dart'),
            orElse: () => '',
          );
      expect(
        reportStep,
        isNotEmpty,
        reason: 'the report generation step must exist',
      );
      expect(
        reportStep,
        contains('--require-all'),
        reason:
            'The report step must pass --require-all, so an out-of-scope file '
            'is an ERROR rather than a note. Without it a subset run produces '
            'a perfectly green report.',
      );

      // Every file in the suite must actually exist — a missing file would
      // silently shrink the gate.
      final suiteFiles = Directory('integration_test')
          .listSync()
          .whereType<File>()
          .where((f) => f.path.endsWith('_test.dart'))
          .map((f) => f.uri.pathSegments.last)
          .toList()
        ..sort();
      expect(
        suiteFiles,
        isNotEmpty,
        reason: 'the integration suite must not be empty',
      );
      for (final name in suiteFiles) {
        expect(
          File('integration_test/$name').existsSync(),
          isTrue,
          reason: '$name is part of the release gate',
        );
      }
    });

    test('E2E files that write to the device storage clean it up first', () {
      // The app's private storage survives an emulator restart — and the
      // runner restarts the emulator between files — so anything a file
      // writes there is still there for the NEXT run of that file. Firestore
      // is wiped between runs; the device's files are not.
      //
      // `full_backup_test` wrote an automatic snapshot into the app's
      // documents directory. On its second run that stale snapshot was still
      // there, and the shrink-guard correctly refused to overwrite the "more
      // complete" copy (overwriting it is what destroyed the only local
      // backup on 2026-10-21) — so the write returned false and the file
      // failed, having passed on the first run.
      //
      // The fix belongs in the TEST, not in the guard: a data-loss guard must
      // never be weakened to make a test pass.
      final source = File(
        'integration_test/full_backup_test.dart',
      ).readAsStringSync();

      expect(
        source,
        contains('clearLocalSnapshot'),
        reason:
            'The file must clear the device storage it writes to, or it '
            'fails on every run after the first.',
      );

      // It must be cleared BEFORE the write, not only after: the stale copy
      // from the previous run is what blocks the write.
      final clearIndex = source.indexOf('clearLocalSnapshot');
      final writeIndex = source.indexOf('writeLocalSnapshot');
      expect(
        clearIndex,
        isNonNegative,
        reason: 'The device storage must be cleared.',
      );
      expect(writeIndex, isNonNegative);
      expect(
        clearIndex,
        lessThan(writeIndex),
        reason:
            'The storage must be cleared BEFORE the write — clearing it '
            'only afterwards leaves the stale copy in place for the next run.',
      );
    });

    test('integration job must not be permanently disabled', () {
      final integration = job('integration_test');
      // The E2E suite is the release gate. It used to be opt-in: it ran only
      // on an explicit `workflow_dispatch` with the `run_integration_tests`
      // input turned on, and the publish jobs accepted a SKIPPED run. A
      // release could therefore publish having never been driven end-to-end.
      //
      // The old guard looked for the literal "false &&", a pattern the
      // workflow never used: the job was switched off with `if: ${{ false }}`.
      // The guard therefore stayed green no matter what the job's `if:` said
      // — it could not detect a real disable at all.
      //
      // The disable is now detected structurally. Exactly ONE job-level `if:`
      // may switch the job off, it must be the explicit `${{ false }}` marker,
      // and the release gate must be consistent with the job's state.
      final explicitFalse = RegExp(
        r'^\s*if:\s*\$\{\{\s*false\s*\}\}',
        multiLine: true,
      ).allMatches(integration);
      final booleanFalse = RegExp(
        r'^\s*if:\s*false\s*$',
        multiLine: true,
      ).allMatches(integration);
      final disables = explicitFalse.length + booleanFalse.length;
      expect(
        disables,
        lessThanOrEqualTo(1),
        reason:
            'The integration job must not be switched off by more than one '
            'condition — a second disable hides the first.',
      );
      expect(
        integration.contains('false &&'),
        isFalse,
        reason: 'Integration tests must not be disabled with "false &&".',
      );

      final disabled = disables == 1;
      if (disabled) {
        // Disabled: the publish gate must NOT open up for it. A deliberately
        // disabled E2E suite blocks the release rather than waving it
        // through — that is the fail-closed half of the gate.
        for (final name in ['build', 'release', 'build_web']) {
          expect(
            jobIf(name),
            isNot(contains("needs.integration_test.result == 'skipped'")),
            reason:
                'a deliberately disabled E2E suite must block the release, '
                'not open the gate for it',
          );
        }
      } else {
        // Enabled: the suite is a real gate and must be able to block.
        expect(
          job('build'),
          contains("needs.integration_test.result == 'success'"),
          reason:
              'an enabled E2E suite must be able to block the release; a '
              'skipped run must not be enough',
        );
      }
    });

    test('the integration job runs on every push, not on an opt-in', () {
      final integration = job('integration_test');
      final gate = jobIf('integration_test');

      expect(
        gate,
        contains("github.event_name == 'push'"),
        reason:
            'The E2E suite is the release gate, so it must run on every '
            'master push without anybody opting in. It was dispatch-only '
            'while the publish jobs accepted a SKIPPED run — which meant a '
            'release could publish having never been driven end-to-end.',
      );
      expect(
        gate,
        contains('inputs.run_integration_tests == true'),
        reason:
            'The dispatch input must still be able to start the suite on '
            'demand (a push and a nightly already run it).',
      );
      expect(
        integration,
        isNot(contains("github.event_name == 'pull_request'")),
        reason:
            'The suite wipes the shared test accounts, and a pull request '
            'from a fork has no access to the credentials.',
      );

      // The dispatch input must default to ON: the whole point is that the
      // suite runs by default, not only when an operator remembers to tick
      // a checkbox.
      final onBlock = workflow.split('\non:\n')[1].split('\njobs:\n')[0];
      final inputStart = onBlock.indexOf('run_integration_tests:');
      final inputEnd = onBlock.indexOf('deploy_firebase:');
      expect(inputStart, isNonNegative, reason: 'the dispatch input is gone');
      expect(inputEnd, greaterThan(inputStart));
      expect(
        onBlock.substring(inputStart, inputEnd),
        contains('default: true'),
        reason:
            'The `run_integration_tests` input must default to ON — the suite '
            'is the release gate and must not depend on a manual tick.',
      );

      // The release gate has to tolerate the skipped run: the job is skipped
      // on every event except a push or an E2E-enabled dispatch.
      expect(
        job('build'),
        contains("needs.integration_test.result == 'success'"),
        reason:
            'The build must only proceed on a GREEN E2E run. It used to also '
            'accept "skipped", which is what let a release publish untested.',
      );
    });

    test('the emulator GPU mode is one overridable setting, used everywhere', () {
      // The software renderer (`swiftshader_indirect`, the emulator's legacy
      // alias for `swiftshader`) SEGFAULTS on some desktop graphics stacks:
      // the emulator dies with SIGSEGV before it registers with adb, so every
      // E2E file is skipped as "emulator dead" and the run reports
      // "0 failed, 22 skipped" instead of the truth. A workstation with a
      // usable GPU has to be able to switch renderers.
      //
      // So the mode is a single env var, read by BOTH the action's launch
      // options and the runner script's per-file restarts. If the two
      // disagreed, the first file would run on one renderer and every later
      // file on another.
      final runner = File('tool/run_integration_tests.sh').readAsStringSync();

      expect(
        workflow,
        contains('E2E_GPU_MODE'),
        reason: 'The GPU mode must be a single, overridable setting.',
      );
      expect(
        runner,
        contains('E2E_GPU_MODE'),
        reason:
            'The E2E runner must honour the same GPU mode the workflow used to '
            'launch the emulator.',
      );

      // Every `emulator-options:` line in the workflow must take the mode from
      // that variable instead of hard-coding one.
      final optionLines = workflow
          .split('\n')
          .where((line) => line.trimLeft().startsWith('emulator-options:'))
          .toList();
      expect(
        optionLines,
        isNotEmpty,
        reason: 'The workflow must boot an emulator somewhere.',
      );
      for (final line in optionLines) {
        expect(
          line,
          contains(r'-gpu ${{ env.E2E_GPU_MODE }}'),
          reason:
              'Every emulator launch must use the shared GPU mode, otherwise a '
              'workstation that needs a different renderer silently boots one '
              'renderer and restarts with another. Found: $line',
        );
      }

      // The runner's default must match the workflow's default, so a run that
      // does not set the variable behaves identically on both.
      final workflowDefault = RegExp(
        r'E2E_GPU_MODE:\s*"([^"]+)"',
      ).firstMatch(workflow)?.group(1);
      final runnerDefault = RegExp(
        r'E2E_GPU_MODE="\$\{E2E_GPU_MODE:-([^}]+)\}"',
      ).firstMatch(runner)?.group(1);
      expect(workflowDefault, isNotNull);
      expect(runnerDefault, isNotNull);
      expect(
        runnerDefault,
        workflowDefault,
        reason:
            'The runner script and the workflow must default to the same GPU '
            'mode, or a local run and a CI run render differently.',
      );
    });

    test('the E2E viewport is pinned to one screen size, everywhere', () {
      // The E2E suite is written for ONE viewport: 1080x2400 @ 420dpi is
      // 411x914 logical pixels. The CI runner image's AVD is created without
      // a hardware profile, so it gets the SDK's default 320x640 mdpi
      // screen — a completely different layout.
      //
      // A viewport mismatch is SILENT: the app runs, the tests launch, and
      // the failures look like app bugs (a field that scrolls out of view
      // makes the tap miss it -> "The IME never attached to the field"; a
      // card that never renders makes the file time out waiting for it).
      // The first CI dispatch produced 14 such failures out of 26 files.
      //
      // So the size must be pinned in the AVD config (the runner restarts
      // the emulator per file with `-avd <name>` and no skin flags, so a
      // command-line flag would only apply to the FIRST file), and the
      // runner must assert the viewport after every boot.
      final runner = File('tool/run_integration_tests.sh').readAsStringSync();
      final pinScript = File('tool/ci_emulator_config.sh');

      expect(
        pinScript.existsSync(),
        isTrue,
        reason: 'The AVD config that pins the CI screen must exist.',
      );
      expect(
        workflow,
        contains('pre-emulator-launch-script: bash tool/ci_emulator_config.sh'),
        reason:
            'The AVD must be pinned BEFORE the first launch — the runner '
            'script restarts the emulator per file with `-avd`, so the size '
            'has to live in the AVD config, not in a launch flag.',
      );

      // The runner must assert the viewport, not just hope for it: a silent
      // mismatch is exactly what produced 14 bogus app failures.
      expect(
        runner,
        contains('assert_viewport'),
        reason: 'The runner must fail loudly on a viewport mismatch.',
      );
      expect(
        runner,
        contains('E2E_EXPECT_WIDTH'),
        reason:
            'The expected viewport must be overridable, like the GPU '
            'mode, so a developer can point the suite at another screen.',
      );

      // The workflow, the pin script and the runner must all name the SAME
      // screen — three copies of the number that can drift is the failure
      // mode this whole mechanism exists to prevent.
      final workflowWidth = RegExp(
        r'E2E_EXPECT_WIDTH:\s*"([^"]+)"',
      ).firstMatch(workflow)?.group(1);
      final runnerWidth = RegExp(
        r'E2E_EXPECT_WIDTH="\$\{E2E_EXPECT_WIDTH:-([^}]+)\}"',
      ).firstMatch(runner)?.group(1);
      final scriptWidth = RegExp(
        r'E2E_EXPECT_WIDTH:-([0-9]+)\}',
      ).firstMatch(pinScript.readAsStringSync())?.group(1);

      expect(workflowWidth, isNotNull);
      expect(runnerWidth, isNotNull);
      expect(scriptWidth, isNotNull);
      expect(
        runnerWidth,
        workflowWidth,
        reason: 'The workflow and the runner must expect the same width.',
      );
      expect(
        scriptWidth,
        workflowWidth,
        reason:
            'The AVD pin and the post-boot assertion must name the same '
            'width, or the assertion fails on a screen the script just set.',
      );

      // The expected logical size must be the one the suite is written for.
      // 1080x2400 @ 420dpi is 411x914 logical.
      final density = RegExp(
        r'E2E_EXPECT_DENSITY:\s*"([^"]+)"',
      ).firstMatch(workflow)?.group(1);
      expect(density, isNotNull);
      final logicalWidth =
          (int.parse(workflowWidth!) * 160) ~/ int.parse(density!);
      expect(
        logicalWidth,
        411,
        reason:
            'The E2E suite is written against a 411-logical-pixel-wide '
            'screen. Changing the viewport means the suite has to be '
            're-validated on the new one.',
      );
    });

    test(
      'the E2E runner pre-grants the runtime permissions the app asks for',
      () {
        // The location permission prompt is MODAL. An automated test has nobody
        // to tap "Allow", so the app's first render — which waits for the geo
        // lookup — never completes and the Wealth Builder stays on its skeleton
        // grid forever. That is what failed 6 of the 26 CI files.
        //
        // `pm grant` only works on an INSTALLED package, and `flutter test`
        // installs the APK as part of running a file. So the runner has to
        // install the app itself, before the first file, and grant the
        // permissions there.
        final runner = File('tool/run_integration_tests.sh').readAsStringSync();

        expect(
          runner,
          contains('pm grant'),
          reason:
              'The runner must grant the runtime permissions the app would '
              'otherwise ask for at runtime — a modal prompt has no one to '
              'answer it in an automated test.',
        );
        expect(runner, contains('ACCESS_FINE_LOCATION'));
        expect(runner, contains('ACCESS_COARSE_LOCATION'));
        expect(
          runner,
          contains('pm path'),
          reason:
              '`pm grant` fails on a package that is not installed, so the '
              'runner must make sure the app is on the device first.',
        );
        expect(
          runner,
          contains('adb install'),
          reason:
              'The runner must install the app before granting the '
              'permissions.',
        );

        // The grant has to happen for EVERY file, not once: the launch-retry
        // path runs `pm clear`, which resets the runtime permissions.
        final prepareCalls = RegExp(
          r'^\s*prepare_app\s*$',
          multiLine: true,
        ).allMatches(runner).length;
        expect(
          prepareCalls,
          greaterThanOrEqualTo(1),
          reason: 'The preparation must be invoked from the runner.',
        );
        expect(
          runner,
          contains('pm clear'),
          reason:
              'The launch-retry path wipes the app sandbox — and with it '
              'the runtime permissions, which then have to be granted again.',
        );
      },
    );

    test('the E2E runner gives every file enough time to finish', () {
      // `wealth_sweep_1/2/3_test` each drive seven add-verify-delete round
      // trips through the Wealth Builder. On CI's software renderer that took
      // 14+ minutes, and the old 15-minute kill landed DURING the
      // finalization of a test that had already passed ("##[group***✅" then
      // "🎉 0 tests passed.") — the runner then reported a launch-level
      // failure for a green test.
      //
      // A timeout that fires while the tool is finalizing is a HARNESS
      // failure, not an app failure: it turns a green file red.
      final runner = File('tool/run_integration_tests.sh').readAsStringSync();

      final timeoutMatch = RegExp(
        r'timeout\s+"\$\{E2E_FILE_TIMEOUT_MIN:-(\d+)\}m"',
      ).firstMatch(runner);
      expect(
        timeoutMatch,
        isNotNull,
        reason:
            'The per-file timeout must be a single, overridable '
            'setting — hard-coded values drift between the run and the '
            'failure message.',
      );
      final minutes = int.parse(timeoutMatch!.group(1)!);
      expect(
        minutes,
        greaterThanOrEqualTo(25),
        reason:
            'The slowest file needs more than 15 minutes on the software '
            'renderer, so the timeout must leave room for the finalization '
            'that follows the last assertion.',
      );

      // The failure message must quote the SAME value, or the report says
      // "15m timeout" for a 25-minute run.
      expect(
        runner,
        contains(r'launch_reason="${E2E_FILE_TIMEOUT_MIN:-25}m timeout'),
        reason:
            'The launch-failure reason must use the same timeout value '
            'as the run itself.',
      );
      expect(
        runner,
        isNot(contains('launch_reason="15m timeout')),
        reason: 'The hard-coded 15m message is stale.',
      );
    });

    test('a target under the floating nav bar is not "on screen"', () {
      // The bottom navigation bar is a FLOATING OVERLAY: the body scrolls
      // BEHIND it (`extendBody: true` in `adaptive_scaffold.dart`). A target
      // whose centre sits below the bar's top edge is covered by it, so a tap
      // there lands on the NAV and not on the target — and the test then waits
      // for a marker that can never appear.
      //
      // This is the bottom-edge twin of the status-bar trap (the Android
      // status bar owns the top ~24 logical px, the nav pill the bottom
      // ~86). The old 24 px margin let a covered target pass every geometric
      // check: the CI screenshot proved it — "Outstanding" was under the nav
      // pill.
      final reachability = File(
        'integration_test/reachability.dart',
      ).readAsStringSync();
      final helpers = File(
        'integration_test/test_helpers.dart',
      ).readAsStringSync();

      // The logic lives in its own file so it can be UNIT tested: the
      // helpers file is a 2 000-line harness that a widget test cannot
      // import without dragging the whole app bootstrap in.
      expect(File('integration_test/reachability.dart').existsSync(), isTrue);
      expect(
        reachability,
        contains('ModalRoute.of'),
        reason:
            'A target inside a modal route (a bottom sheet) is drawn OVER '
            'the nav bar, so it is never covered — the route check keeps the '
            'bar from shrinking the band for the sheet fields.',
      );
      expect(
        reachability,
        contains('isWithinElement'),
        reason:
            'The nav bar\'s OWN children (the tab icons) are ON the bar, '
            'not under it. Excluding them would break `tapNavTab` — i.e. '
            'every test that switches tabs.',
      );

      // The reachability check itself: it must consult the overlay, and it
      // must NOT use the plain bottom margin (that is the check that let the
      // covered target through).
      final reachable = _functionBody(reachability, 'bool isReachable(');
      expect(
        reachable,
        contains('isCoveredByOverlay'),
        reason: 'The reachability check must consult the overlay.',
      );
      expect(
        reachable,
        contains('isInsideView'),
        reason:
            'The reachability check must enforce the view bound. The overlay '
            'check is an ADDITIONAL exclusion, not a replacement for it.',
      );
      expect(
        reachable,
        isNot(contains('size.height - margin')),
        reason:
            'The plain bottom margin is the check that let a nav-covered '
            'target through.',
      );

      // The overlay exclusion does NOT REPLACE the view bound. It replaced
      // it for a while, and on a pushed screen (the General settings screen
      // has no nav bar at all) the bottom bound vanished: a target ~1300 px
      // down the list was called "reachable", the scroll helper returned
      // without scrolling, and the tap landed on nothing. The two checks are
      // INDEPENDENT exclusions.
      final insideView = _functionBody(reachability, 'bool isInsideView(');
      expect(
        insideView,
        contains('rect.center.dy > size.height'),
        reason:
            'The target must be inside the VIEW. The overlay check is an '
            'additional exclusion, not a replacement for the view bound.',
      );

      // The overlay exclusion is GEOMETRIC: the pill's background only
      // absorbs a tap over its rounded rectangle, so the hit test cannot
      // see the corner arcs or the margin strip around it.
      final coveredByOverlay = _functionBody(
        reachability,
        'bool isCoveredByOverlay(',
      );
      expect(
        coveredByOverlay,
        contains('center.dy > coverTop'),
        reason:
            'A target whose centre is below the overlay\'s top edge is '
            'covered by it and must not be treated as reachable.',
      );

      // "On screen" is not the same thing as "reachable": a target can be
      // inside the view and still be painted over. The hit test is the
      // honest criterion — it is exactly what the framework does with the
      // pointer event.
      expect(
        reachable,
        contains('isHitTestable'),
        reason:
            'The reachability check must verify that a tap at the '
            "target's centre would actually reach it.",
      );
      expect(
        reachability,
        contains('isRenderObjectAncestorOfTarget'),
        reason:
            'The hit test must use the framework\'s own ancestor check — '
            'the same one Flutter uses for `warnIfMissed` — so the harness '
            'and the framework agree about what "the tap arrived" means.',
      );

      // The helpers must pass the REAL nav bar as the overlay, and both
      // helpers must share that ONE check, or they drift apart again.
      final wrapper = _functionBody(helpers, 'bool _isReachable(');
      expect(
        wrapper,
        contains('find.byType(BottomNavBar)'),
        reason: 'The overlay is the app\'s floating nav bar.',
      );
      final scroll = _functionBody(helpers, 'Future<bool> scrollUntilVisible(');
      expect(
        scroll,
        contains('_isReachable'),
        reason: 'The scroll helper must use the shared reachability check.',
      );
      final tap = _functionBody(helpers, 'Future<void> tapWhenVisible(');
      expect(
        tap,
        contains('_isReachable'),
        reason: 'The tap helper must use the shared reachability check.',
      );
    });

    test('the report generator is told the real scope of the run', () {
      // The report used to assume the run covered EVERY file in
      // integration_test/, so a subset run (the master-push release gate)
      // rendered the 22 unselected files as INTERRUPTED — a false red — and,
      // worse, those INTERRUPTED rows were counted by NOTHING: the summary
      // read "0 failed, 0 skipped" and the tool exited 0, so a run that never
      // executed a selected file still produced a green report and a
      // published release.
      //
      // The fix is a scope manifest: the runner records what it was asked to
      // cover, and the report reads it. Both halves are pinned here.
      final runner = File('tool/run_integration_tests.sh').readAsStringSync();
      expect(
        runner,
        contains('tool/write_e2e_scope_manifest.sh'),
        reason:
            'The runner must write the scope through the dedicated helper. The '
            'inline shell it replaced joined the file list into ONE line, '
            'which matches no suite and turns every push red — and the file '
            'still looked like an ordinary manifest on disk.',
      );
      expect(
        File('tool/write_e2e_scope_manifest.sh').existsSync(),
        isTrue,
        reason: 'The scope manifest writer must exist.',
      );
      expect(
        runner,
        contains('selected_files.txt'),
        reason: 'The runner must record the files the run was scoped to.',
      );
      // The helper is invoked through `bash` on purpose: a script that loses
      // its executable bit (a zip round-trip, a patch applied on a filesystem
      // that drops the mode) would otherwise fail with "permission denied"
      // at the exact moment the scope is being recorded — before any test
      // has run — and the whole suite would abort with no manifest.
      expect(
        runner,
        contains('bash tool/write_e2e_scope_manifest.sh'),
        reason:
            'The runner must invoke the scope writer through `bash`, so it '
            'does not depend on the executable bit surviving checkout.',
      );

      final integration = job('integration_test');
      expect(
        integration,
        contains('--selected=build/report/selected_files.txt'),
        reason:
            'The report step must be given the scope manifest. Without it the '
            'generator falls back to assuming the whole suite ran.',
      );
    });

    test('a report with a problem fails the integration job', () {
      // The generator exits 1 when it finds a problem. The step runs with
      // `if: always()` so it still runs on a red suite — and its non-zero
      // exit is what turns "an in-scope file never produced a result" into a
      // red job, which is what stops the release.
      final integration = job('integration_test');
      expect(
        integration,
        contains('dart run tool/generate_test_report.dart'),
        reason: 'The report step must exist and must be the one that fails.',
      );
      final generator = File('tool/generate_test_report.dart').readAsStringSync();
      expect(
        generator,
        contains('exitCode = exitCodeFor(outcome)'),
        reason:
            'The generator must propagate its verdict to the process exit '
            'code — a report that found a problem has to fail the job.',
      );
    });

    test('the release smoke test installs the built artifact', () {
      final smoke = job('android_smoke');
      expect(smoke, contains('bash tool/smoke_release_apk.sh'));
      expect(
        File('tool/smoke_release_apk.sh').existsSync(),
        isTrue,
        reason:
            'R8 minify is ON: a release-only crash is invisible to every '
            'debug-build test.',
      );
    });

    test('publishing jobs refuse to run off master', () {
      for (final name in ['build', 'release', 'build_web']) {
        expect(
          job(name),
          contains("github.ref == 'refs/heads/master'"),
          reason:
              '$name must not publish from a manually dispatched feature '
              'branch.',
        );
      }
    });

    test('E2E fails fast when its credentials are missing', () {
      expect(
        job('integration_test'),
        contains('Validate E2E credentials'),
        reason:
            'Empty dart-defines surface as a misleading '
            'firebase_auth/channel-error after the emulator has booted.',
      );
    });

    test('rules are validated against both emulators', () {
      final rules = job('rules');
      expect(rules, contains('bash tool/rules_tests/run.sh'));
      expect(File('tool/rules_tests/run.sh').existsSync(), isTrue);
      expect(File('tool/rules_tests/run.js').existsSync(), isTrue);
      expect(
        File('tool/rules_tests/package-lock.json').existsSync(),
        isTrue,
        reason: 'CI installs with `npm ci`, which requires a lockfile.',
      );
    });

    test('every Pro-account E2E file is in the runner PRO_FILES list', () {
      // The runner picks the account by NAME, from a hand-maintained list.
      // A Pro file that is missing from it runs against the FREE account and
      // fails on paywall copy — a failure that reads like a product bug and
      // is not one.
      //
      // This used to be a silent trap because the full suite only ran on a
      // manual dispatch. Now that EVERY file runs on EVERY push, a forgotten
      // entry breaks every push, so the list is pinned against the source.
      final runner = File('tool/run_integration_tests.sh').readAsStringSync();
      final declared = RegExp(
        r'^PRO_FILES="([^"]*)"',
        multiLine: true,
      ).firstMatch(runner);
      expect(
        declared,
        isNotNull,
        reason: 'the runner must declare PRO_FILES',
      );
      final listed = declared!.group(1)!.trim().split(RegExp(r'\s+')).toSet();

      // Every file that signs in with the Pro account.
      final proFiles = <String>{};
      for (final f
          in Directory('integration_test').listSync().whereType<File>()) {
        if (!f.path.endsWith('_test.dart')) continue;
        if (f.readAsStringSync().contains('TestAccount.pro')) {
          proFiles.add(f.uri.pathSegments.last);
        }
      }
      expect(
        proFiles,
        isNotEmpty,
        reason: 'the suite must still exercise the Pro account',
      );

      for (final name in proFiles) {
        expect(
          listed,
          contains(name.replaceFirst('.dart', '')),
          reason:
              '$name signs in with TestAccount.pro, so the runner must give it '
              'the Pro account. Without this entry it runs against the free '
              'account and fails on paywall copy.',
        );
      }
    });

    test('production rules deploy is dispatch-only and dry-run first', () {
      final deploy = job('deploy_firebase');
      expect(
        deploy,
        contains("github.event_name == 'workflow_dispatch'"),
        reason: 'A push must never change production security rules.',
      );
      expect(deploy, contains("github.event.inputs.deploy_firebase == 'true'"));
      expect(deploy, contains("github.ref == 'refs/heads/master'"));
      expect(deploy, contains("needs.test.result == 'success'"));
      expect(deploy, contains("needs.rules.result == 'success'"));
      expect(deploy, contains('environment: production'));
      expect(deploy, contains('--non-interactive'));
      expect(deploy, contains('moneycontroljustaman045'));
      expect(
        deploy.indexOf('--dry-run'),
        lessThan(deploy.indexOf('Deploy Firestore rules')),
        reason:
            'The dry run must compile the rules before anything is written.',
      );
      // This project stays on the Spark plan, where Cloud Storage cannot be
      // provisioned: `--only storage` always aborts with "Firebase Storage has
      // not been set up" and would prevent the Firestore rules — the ones that
      // actually guard user data — from deploying at all.
      expect(
        deploy,
        isNot(contains(',storage')),
        reason:
            'No Storage bucket exists on Spark; adding the target aborts '
            'the whole deploy.',
      );
      expect(deploy, contains('Deploy Firestore rules and indexes'));
      expect(
        deploy,
        contains(r'FIREBASE_TOKEN: ${{ secrets.FIREBASE_TOKEN }}'),
        reason:
            'The deploy token is read from the environment, never a script.',
      );
    });

    test('Android jobs share one google-services/NDK setup action', () {
      expect(
        File('.github/actions/android-setup/action.yml').existsSync(),
        isTrue,
      );
      for (final name in ['build', 'integration_test']) {
        expect(
          job(name),
          contains('uses: ./.github/actions/android-setup'),
          reason: '$name must not carry its own copy of the secret/NDK steps.',
        );
      }
    });

    test('the web build compiles on every event, not just at deploy time', () {
      expect(
        job('test'),
        contains('flutter build web --release'),
        reason:
            'dart2js rejects types the analyzer accepts; that error must '
            'fail the PR, not the post-merge deploy.',
      );
      expect(job('build_web'), contains('flutter build web --release'));
    });

    test('the CI gate itself stays in place', () {
      final test = job('test');
      expect(test, contains('flutter analyze --no-fatal-infos'));
      expect(test, contains('bash tool/check_ui_strings.sh --strict'));
      expect(test, contains('flutter test'));
    });
  });

  group('security', () {
    test('the workflow token is read-only by default', () {
      final permissions = workflow
          .split('\npermissions:\n')[1]
          .split(RegExp(r'^[A-Za-z]', multiLine: true))[0];
      expect(permissions, contains('contents: read'));
      expect(
        workflow,
        isNot(contains('pages: write')),
        reason:
            'peaceiris/actions-gh-pages pushes a branch; it never uses the '
            'Pages API.',
      );
      expect(workflow, isNot(contains('id-token: write')));
    });

    test('only the pushing jobs get contents: write', () {
      expect(job('test'), contains('contents: read'));
      expect(job('build'), contains('contents: read'));
      expect(job('deploy_firebase'), contains('contents: read'));
      expect(job('release'), contains('contents: write'));
      expect(job('build_web'), contains('contents: write'));
    });

    test('dependabot cannot re-redden CI for unfixable harness deps', () {
      final config = File('.github/dependabot.yml');
      expect(config.existsSync(), isTrue);
      final yaml = config.readAsStringSync();
      // YAML requires quoting for scoped names (`@grpc/grpc-js` starts with a
      // reserved indicator), so compare without quotes.
      final normalized = yaml.replaceAll('"', '');
      expect(yaml, contains('package-ecosystem: npm'));
      expect(yaml, contains('directory: /tool/rules_tests'));
      // These three are firebase-tools' transitive dependencies (CI-only, never
      // shipped). Their only "fix" downgrades firebase-tools, so Dependabot
      // security jobs fail with `security_update_not_possible` and paint every
      // push red. Removing an ignore re-breaks the default branch.
      for (final dep in <String>[
        'uuid',
        '@grpc/grpc-js',
        '@opentelemetry/core',
      ]) {
        expect(normalized, contains('dependency-name: $dep'));
      }
      expect(yaml, contains('package-ecosystem: github-actions'));
    });

    test('secrets are passed through env, never interpolated into a script', () {
      expect(
        workflow,
        isNot(contains("echo '\${{ secrets.")),
        reason:
            'A secret interpolated into `run:` is rendered into the script '
            'and breaks on quotes.',
      );
      expect(workflow, isNot(contains('echo "\${{ secrets.')));
      expect(workflow, contains(r'$UPLOAD_KEYSTORE'));
      expect(
        workflow,
        contains('UPLOAD_KEYSTORE: \${{ secrets.UPLOAD_KEYSTORE }}'),
      );
      // The google-services secret is forwarded as a composite-action input,
      // where it is read from the environment (`$GS_JSON`).
      final setupAction = File(
        '.github/actions/android-setup/action.yml',
      ).readAsStringSync();
      expect(setupAction, contains(r'$GS_JSON'));
      // action.yml is itself a template — every `${{ … }}` in it is evaluated,
      // including inside `description:`. A `secrets.` reference there fails the
      // job at manifest-load time ("Unrecognized named-value: 'secrets'"), so
      // the secret must reach this action as an input only.
      expect(
        setupAction,
        isNot(contains('secrets.')),
        reason: 'Secrets are not available in a composite action manifest.',
      );
      expect(
        setupAction,
        contains('GS_JSON: \${{ inputs.google_services_json }}'),
      );
      expect(
        workflow,
        contains('google_services_json: \${{ secrets.GOOGLE_SERVICES_JSON }}'),
      );

      // The jobs that never build an Android artifact must not touch the
      // Android Firebase config at all.
      expect(job('test'), isNot(contains('google-services.json')));
      expect(job('build_web'), isNot(contains('google-services.json')));
    });

    test('the CI version commit cannot re-trigger the workflow', () {
      final onBlock = workflow.split('\non:\n')[1].split('\njobs:\n')[0];
      expect(onBlock, contains('- "pubspec.yaml"'));
      expect(onBlock, contains('- "app_version.json"'));
    });

    test('the release-commit guard does not parse the commit message', () {
      // Actions' `contains()`/`startsWith()` are case-insensitive, so a guard
      // like `!contains(head_commit.message, 'CI:')` is false for every commit
      // titled "ci: …" — the version bump is then silently skipped even though
      // the release was published.
      expect(
        workflow,
        isNot(contains('contains(github.event.head_commit.message')),
      );
      expect(
        job('release'),
        contains("github.event.head_commit.committer.name != 'GitHub Actions'"),
        reason:
            'The loop guard must key on the committer identity, not on a '
            'case-insensitive message match.',
      );
    });
  });
}
