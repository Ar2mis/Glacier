"""Offline safety/integration tests; no API calls and no real repo mutations."""
import copy
import importlib.util
import io
import json
import os
from pathlib import Path
import subprocess
import tempfile
import unittest
from unittest.mock import patch

spec = importlib.util.spec_from_file_location('daily_improve', Path(__file__).resolve().parents[1] / 'scripts/daily_improve.py')
di = importlib.util.module_from_spec(spec)
spec.loader.exec_module(di)


class ImprovementTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        self.root = Path(self.temp.name)
        for name, content in {
            '.gitignore': '.daily-improve/\n',
            'ROADMAP.md': '- [ ] DI-01: Fix the example.\n  - Files: Sources/Example.swift, Tests/Example.swift\n  - Acceptance: Test the fix.\n\n- [ ] DI-02: Later.\n  - Files: Sources/Example.swift, Tests/Example.swift\n  - Acceptance: Later test.\n',
            'CHANGELOG.md': '# Changelog\n',
            'README.md': '# Fixture\n',
            'Sources/Example.swift': 'let value = 1\n',
            'Tests/Example.swift': 'precondition(true)\n',
            'scripts/ci.sh': 'exit 0\n',
        }.items():
            path = self.root / name
            path.parent.mkdir(parents=True, exist_ok=True)
            path.write_text(content)
        def git(*args):
            return subprocess.check_output(['git', *args], cwd=self.root, stderr=subprocess.DEVNULL, text=True).strip()
        self.git = git
        git('init')
        git('add', '.')
        git('-c', 'user.name=Fixture', '-c', 'user.email=fixture@example.invalid', 'commit', '-m', 'fixture')
        self.proposal = {'base': git('rev-parse', 'HEAD'), 'task_id': 'DI-01', 'summary': 'Fix example and test it.', 'edits': [
            {'path': 'Sources/Example.swift', 'old': 'let value = 1', 'new': 'let value = 2'},
            {'path': 'Tests/Example.swift', 'old': 'precondition(true)\n', 'new': 'precondition(true)\nprecondition(value == 2)\n'}]}

    def validate(self, proposal=None):
        return di.validate(self.root, di.next_task(self.root), proposal or self.proposal)

    def test_first_unchecked_task(self):
        self.assertEqual(di.next_task(self.root)['id'], 'DI-01')
        path = self.root / 'ROADMAP.md'
        path.write_text(path.read_text().replace('[ ]', '[x]', 1))
        self.assertEqual(di.next_task(self.root)['id'], 'DI-02')
        path.write_text(path.read_text().replace('[ ]', '[x]'))
        self.assertIsNone(di.next_task(self.root))

    def test_valid_exact_replacements(self):
        self.assertEqual(self.validate()['Sources/Example.swift'], 'let value = 2\n')

    def model_result(self, proposal=None):
        proposal = proposal or self.proposal
        return {key: copy.deepcopy(proposal[key]) for key in ('summary', 'edits')}

    def test_generation_repairs_missing_match_without_applying_code(self):
        bad = self.model_result()
        bad['edits'][0]['old'] = 'invented source snippet'
        requests = []
        def request(body, key):
            requests.append(body)
            self.assertEqual(self.git('status', '--porcelain'), '')
            self.assertEqual((self.root / 'Sources/Example.swift').read_text(), 'let value = 1\n')
            return bad if len(requests) == 1 else self.model_result()
        with patch.object(di, 'run_checks', side_effect=AssertionError('must not execute generated code')):
            result = di.generate_proposal(self.root, di.next_task(self.root), 'fixture', 'dummy', request)
        self.assertEqual(result, self.proposal)
        self.assertEqual(len(requests), 2)
        self.assertIn('old text matches 0 times', requests[1]['instructions'])
        self.assertNotIn('invented source snippet', requests[1]['instructions'])
        self.assertEqual(requests[0]['input'], requests[1]['input'])
        self.assertEqual(self.git('status', '--porcelain'), '')
        self.assertEqual(json.loads((self.root / '.daily-improve/proposal.json').read_text()), result)

    def test_whitespace_is_repaired_before_draft_job(self):
        bad = self.model_result()
        bad['edits'][0]['new'] += '   '
        with self.assertRaises(di.ProposalRepairError):
            self.validate(dict(bad, base=self.proposal['base'], task_id='DI-01'))
        with patch.object(di, 'call_api', side_effect=[bad, self.model_result()]) as request:
            proposal = di.generate_proposal(self.root, di.next_task(self.root), 'fixture', 'dummy')
        self.assertEqual(request.call_count, 2)
        self.assertIn('whitespace', request.call_args.args[0]['instructions'])
        di.prepare_draft(self.root, proposal)
        self.git('diff', '--check')

    def test_generation_exhaustion_keeps_main_and_completion_untouched(self):
        bad = self.model_result()
        bad['edits'][0]['old'] = 'not found'
        out = self.root / '.daily-improve'
        out.mkdir()
        (out / 'proposal.json').write_text('stale artifact')
        with patch.object(di, 'call_api', return_value=bad) as request:
            with self.assertRaisesRegex(di.ImprovementError, 'exhausted'):
                di.generate_proposal(self.root, di.next_task(self.root), 'fixture', 'dummy')
        self.assertEqual(request.call_count, 3)
        self.assertFalse((out / 'proposal.json').exists())
        self.assertEqual(self.git('status', '--porcelain'), '')
        self.assertEqual(self.git('rev-parse', 'HEAD'), self.proposal['base'])
        self.assertIn('[ ] DI-01', (self.root / 'ROADMAP.md').read_text())

    def test_generation_does_not_retry_scope_or_api_failures(self):
        bad = self.model_result()
        bad['edits'][0]['path'] = '.github/workflows/daily-improve.yml'
        for outcome in [bad, di.ImprovementError('OpenAI request failed (HTTP 401); response body withheld.')]:
            with self.subTest(outcome=type(outcome).__name__):
                with patch.object(di, 'call_api', side_effect=[outcome]) as request:
                    with self.assertRaises(di.ImprovementError):
                        di.generate_proposal(self.root, di.next_task(self.root), 'fixture', 'dummy')
                self.assertEqual(request.call_count, 1)
                self.assertEqual(self.git('status', '--porcelain'), '')
                self.assertFalse((self.root / '.daily-improve/proposal.json').exists())

    def test_generation_refuses_a_changed_checkout(self):
        def request(body, key):
            (self.root / 'README.md').write_text('concurrent user change\n')
            return self.model_result()
        with self.assertRaises(di.ImprovementError):
            di.generate_proposal(self.root, di.next_task(self.root), 'fixture', 'dummy', request)
        self.assertEqual((self.root / 'README.md').read_text(), 'concurrent user change\n')
        self.assertFalse((self.root / '.daily-improve/proposal.json').exists())

    def test_duplicate_eof_newlines_do_not_block_draft_or_verification(self):
        proposal = copy.deepcopy(self.proposal)
        proposal['edits'][0]['new'] = 'let value = 2\n\n'
        proposal['edits'][1]['new'] += '\n\n'
        expected = self.validate(proposal)
        self.assertEqual(expected['Sources/Example.swift'], 'let value = 2\n')
        self.assertEqual(expected['Tests/Example.swift'], 'precondition(true)\nprecondition(value == 2)\n')
        di.prepare_draft(self.root, proposal)
        self.assertEqual((self.root / 'Sources/Example.swift').read_text(), expected['Sources/Example.swift'])
        self.git('diff', '--check')
        self.assertIn('- [ ] DI-01:', (self.root / 'ROADMAP.md').read_text())

    def test_stale_commit_and_task_rejected(self):
        for field, value in [('base', '0' * 40), ('task_id', 'DI-02')]:
            proposal = copy.deepcopy(self.proposal)
            proposal[field] = value
            with self.assertRaises(di.ImprovementError):
                self.validate(proposal)

    def test_unsafe_paths_and_scope_rejected(self):
        for path in ['../secret', '/tmp/evil.swift', '.github/workflows/ci.yml', 'scripts/ci.sh', 'Sources/Other.swift']:
            proposal = copy.deepcopy(self.proposal)
            proposal['edits'][0]['path'] = path
            with self.assertRaises(di.ImprovementError):
                self.validate(proposal)

    def test_symlink_rejected(self):
        path = self.root / 'Sources/Example.swift'
        path.unlink()
        path.symlink_to(self.root / 'README.md')
        with self.assertRaises(di.ImprovementError):
            self.validate()

    def test_ambiguous_and_missing_matches_rejected(self):
        for old in ['', 'absent', 'e']:
            proposal = copy.deepcopy(self.proposal)
            proposal['edits'][0]['old'] = old
            with self.assertRaises(di.ImprovementError):
                self.validate(proposal)

    def test_tests_required_and_cannot_weaken_existing_assertions(self):
        proposal = copy.deepcopy(self.proposal)
        proposal['edits'].pop()
        with self.assertRaises(di.ImprovementError):
            self.validate(proposal)
        proposal = copy.deepcopy(self.proposal)
        proposal['edits'][1]['new'] = '// assertion removed\nprecondition(value == 2)\n'
        with self.assertRaises(di.ImprovementError):
            self.validate(proposal)

    def test_oversized_change_rejected(self):
        proposal = copy.deepcopy(self.proposal)
        proposal['edits'][0]['new'] = '\n'.join('// extra' for _ in range(401))
        with self.assertRaises(di.ImprovementError):
            self.validate(proposal)

    def test_secret_detection_without_echo(self):
        fake = 'sk-' + 'a' * 30
        with self.assertRaises(di.ImprovementError) as raised:
            di.scan_secrets(fake)
        self.assertNotIn(fake, str(raised.exception))

    def test_child_environment_excludes_credentials_and_actions_commands(self):
        with patch.dict(os.environ, {'OPENAI_API_KEY': 'dummy', 'GH_TOKEN': 'dummy', 'GITHUB_TOKEN': 'dummy', 'GITHUB_OUTPUT': '/tmp/output', 'ACTIONS_RUNTIME_TOKEN': 'dummy'}):
            env = di.child_env()
        self.assertTrue(set(env).isdisjoint({'OPENAI_API_KEY', 'GH_TOKEN', 'GITHUB_TOKEN', 'GITHUB_OUTPUT', 'ACTIONS_RUNTIME_TOKEN'}))
        self.assertEqual(env['CI'], 'true')

    def test_success_marks_only_selected_task_after_two_checks(self):
        observations = []
        def runner(root):
            self.assertIn('[ ] DI-01', (root / 'ROADMAP.md').read_text())
            observations.append((root / 'Sources/Example.swift').read_text())
        di.apply_proposal(self.root, self.proposal, runner=runner)
        self.assertEqual(observations, ['let value = 1\n', 'let value = 2\n'])
        self.assertIn('[x] DI-01', (self.root / 'ROADMAP.md').read_text())
        self.assertIn('[ ] DI-02', (self.root / 'ROADMAP.md').read_text())
        self.assertIn('DI-01', (self.root / 'CHANGELOG.md').read_text())
        self.assertTrue((self.root / '.daily-improve/verified.patch').is_file())
        self.assertEqual(self.git('rev-parse', 'HEAD'), self.proposal['base'])

    def test_portable_keeps_completion_pending_and_labels_report(self):
        before = {name: (self.root / name).read_bytes() for name in ('ROADMAP.md', 'CHANGELOG.md')}
        di.apply_proposal(self.root, self.proposal, runner=lambda root: None, portable=True)
        self.assertEqual(before, {name: (self.root / name).read_bytes() for name in before})
        out = self.root / '.daily-improve'
        self.assertTrue((out / 'unverified.patch').is_file())
        self.assertFalse((out / 'verified.patch').exists())
        self.assertIn('Native build not verified', (out / 'report.md').read_text())
        self.assertIn('Swift regression tests were NOT run', (out / 'report.md').read_text())
        for name in before:
            self.assertNotIn('diff --git a/' + name, (out / 'unverified.patch').read_text())

    def test_portable_runner_never_invokes_native_suite(self):
        with patch.object(di.subprocess, 'run') as run:
            run.return_value.returncode = 0
            run.return_value.stdout = b'portable checks passed'
            di.run_checks(self.root, portable=True)
            self.assertEqual(run.call_count, 1)
            self.assertEqual(run.call_args.args[0], ('bash', 'scripts/ci-portable.sh'))

    def test_portable_failure_removes_stale_artifacts_and_restores_source(self):
        out = self.root / '.daily-improve'
        out.mkdir()
        for name in ('verified.patch', 'unverified.patch', 'report.md', 'base.txt'):
            (out / name).write_text('stale')
        calls = []
        def runner(root):
            calls.append(1)
            if len(calls) == 2:
                raise di.ImprovementError('portable failure')
        with self.assertRaises(di.ImprovementError):
            di.apply_proposal(self.root, self.proposal, runner=runner, portable=True)
        self.assertFalse(list(out.iterdir()))
        self.assertEqual((self.root / 'Sources/Example.swift').read_text(), 'let value = 1\n')
        self.assertIn('[ ] DI-01', (self.root / 'ROADMAP.md').read_text())

    def test_prepare_draft_never_runs_checks_or_records_completion(self):
        originals = {name: (self.root / name).read_bytes() for name in ('ROADMAP.md', 'CHANGELOG.md')}
        with patch.object(di, 'run_checks', side_effect=AssertionError('must not execute checks')):
            di.prepare_draft(self.root, self.proposal)
        self.assertEqual((self.root / 'Sources/Example.swift').read_text(), 'let value = 2\n')
        self.assertEqual(originals, {name: (self.root / name).read_bytes() for name in originals})
        self.assertIn('verification pending', (self.root / '.daily-improve/report.md').read_text())
        self.assertFalse((self.root / '.daily-improve/verified.patch').exists())

    def test_automatic_portable_completion_records_actual_evidence(self):
        observations = []
        def runner(root):
            observations.append(1)
            self.assertIn('[ ] DI-01', (root / 'ROADMAP.md').read_text())
        di.apply_proposal(self.root, self.proposal, runner=runner, portable=True, complete_portable=True)
        self.assertEqual(len(observations), 2)
        self.assertIn('[x] DI-01', (self.root / 'ROADMAP.md').read_text())
        self.assertIn('[ ] DI-02', (self.root / 'ROADMAP.md').read_text())
        self.assertIn('native Swift build/tests NOT run', (self.root / 'CHANGELOG.md').read_text())
        out = self.root / '.daily-improve'
        self.assertTrue((out / 'verified.patch').exists())
        self.assertFalse((out / 'unverified.patch').exists())
        self.assertIn('automatic squash merge', (out / 'report.md').read_text())
        self.assertNotIn('all seven Swift verification suites', (out / 'report.md').read_text())

    def test_automatic_completion_rolls_back_when_checks_fail(self):
        calls = []
        def runner(root):
            calls.append(1)
            if len(calls) == 2:
                raise di.ImprovementError('checks failed')
        with self.assertRaises(di.ImprovementError):
            di.apply_proposal(self.root, self.proposal, runner=runner, portable=True, complete_portable=True)
        self.assertIn('[ ] DI-01', (self.root / 'ROADMAP.md').read_text())
        self.assertEqual((self.root / 'CHANGELOG.md').read_text(), '# Changelog\n')
        self.assertEqual((self.root / 'Sources/Example.swift').read_text(), 'let value = 1\n')
        self.assertFalse((self.root / '.daily-improve/verified.patch').exists())

    def test_failed_baseline_or_changed_checks_roll_back(self):
        originals = {p: (self.root / p).read_bytes() for p in di.tracked(self.root)}
        for fail_on in (1, 2):
            calls = []
            def runner(root):
                calls.append(1)
                if len(calls) == fail_on:
                    raise di.ImprovementError('fixture failure')
            with self.assertRaises(di.ImprovementError):
                di.apply_proposal(self.root, self.proposal, runner=runner)
            self.assertEqual(originals, {p: (self.root / p).read_bytes() for p in originals})
            self.assertFalse((self.root / '.daily-improve/verified.patch').exists())

    def test_changes_to_protected_files_during_checks_rejected(self):
        calls = []
        def runner(root):
            calls.append(1)
            if len(calls) == 2:
                (root / 'scripts/ci.sh').write_text('malicious change\n')
        with self.assertRaises(di.ImprovementError):
            di.apply_proposal(self.root, self.proposal, runner=runner)
        self.assertEqual((self.root / 'scripts/ci.sh').read_text(), 'exit 0\n')

    def test_dirty_checkout_rejected_before_checks(self):
        (self.root / 'README.md').write_text('user work\n')
        with self.assertRaises(di.ImprovementError):
            di.apply_proposal(self.root, self.proposal, runner=lambda root: self.fail('must not run'))
        self.assertEqual((self.root / 'README.md').read_text(), 'user work\n')

    def test_api_shape_and_completed_output(self):
        body = di.response_body('gpt-4.1', '{}')
        self.assertFalse(body['store'])
        self.assertTrue(body['text']['format']['strict'])
        class Reply:
            def __enter__(self): return self
            def __exit__(self, *args): pass
            def read(self, limit):
                return json.dumps({'status': 'completed', 'output': [{'type': 'message', 'content': [{'type': 'output_text', 'text': json.dumps({'summary': 'example', 'edits': []})}]}]}).encode()
        with patch.object(di.urllib.request, 'build_opener') as opener:
            opener.return_value.open.return_value = Reply()
            self.assertEqual(di.call_api(body, 'dummy')['summary'], 'example')
            request = opener.return_value.open.call_args.args[0]
            self.assertEqual(request.full_url, 'https://api.openai.com/v1/responses')


class APIRecoveryTests(unittest.TestCase):
    def failure(self, code='rate_limit_exceeded', kind='tokens', status=429, header=None, payload=None):
        data = payload if payload is not None else json.dumps({'error': {
            'code': code, 'type': kind, 'message': 'PRIVATE provider message must never appear'
        }}).encode()
        return di.urllib.error.HTTPError('https://api.openai.com/v1/responses', status,
            'PRIVATE status text', {} if header is None else {'Retry-After': header}, io.BytesIO(data))

    def success(self):
        return io.BytesIO(json.dumps({'status': 'completed', 'output': [{
            'type': 'message', 'content': [{'type': 'output_text', 'text': '{"summary":"ok","edits":[]}'}]
        }]}).encode())

    def test_quota_and_spending_limits_never_retry(self):
        for code in ('credit_balance_exhausted', 'insufficient_quota', 'billing_hard_limit_reached',
                     'project_spend_limit_exceeded', 'organization_spend_limit_exceeded',
                     'organization_usage_limit_exceeded'):
            with self.subTest(code=code), patch.object(di.urllib.request, 'build_opener') as opener, patch.object(di.time, 'sleep') as sleep:
                opener.return_value.open.side_effect = self.failure(code, 'insufficient_quota')
                with self.assertRaises(di.APIQuotaError) as caught:
                    di.call_api({}, 'dummy')
                self.assertIn(code, str(caught.exception))
                self.assertNotIn('PRIVATE', str(caught.exception))
                self.assertEqual(opener.return_value.open.call_count, 1)
                sleep.assert_not_called()

    def test_quota_type_takes_precedence_over_rate_code(self):
        with self.assertRaisesRegex(di.APIQuotaError, 'insufficient_quota'):
            di.api_failure(self.failure(kind='insufficient_quota'))

    def test_service_failure_retries_but_auth_failure_with_quota_body_does_not(self):
        with patch.object(di.urllib.request, 'build_opener') as opener, patch.object(di.time, 'sleep') as sleep:
            opener.return_value.open.side_effect = [self.failure(status=503, header='5'), self.success()]
            self.assertEqual(di.call_api({}, 'dummy')['summary'], 'ok')
            sleep.assert_called_once_with(5)
        with patch.object(di.urllib.request, 'build_opener') as opener:
            opener.return_value.open.side_effect = self.failure('insufficient_quota', status=401)
            with self.assertRaisesRegex(di.ImprovementError, 'authentication failed') as caught:
                di.call_api({}, 'dummy')
            self.assertNotIsInstance(caught.exception, di.APIQuotaError)

    def test_only_scheduled_proposal_mode_defers_confirmed_quota(self):
        with tempfile.TemporaryDirectory() as tmp, patch.object(di, 'clean'), patch.object(di, 'next_task', return_value={'id': 'DI-01'}), patch.object(di, 'apply_proposal') as apply:
            summary = Path(tmp) / 'summary.md'
            with patch.dict(os.environ, {'GITHUB_STEP_SUMMARY': str(summary)}), patch.object(di, 'generate_proposal', side_effect=di.APIQuotaError('credit_balance_exhausted')):
                with patch.object(di.sys, 'argv', ['daily', '--propose', '--skip-on-quota']):
                    di.main()
                self.assertIn('No update published', summary.read_text())
                with patch.object(di.sys, 'argv', ['daily', '--propose']), self.assertRaises(di.APIQuotaError):
                    di.main()
            with patch.object(di, 'generate_proposal', side_effect=di.ImprovementError('invalid proposal')), patch.object(di.sys, 'argv', ['daily', '--propose', '--skip-on-quota']), self.assertRaisesRegex(di.ImprovementError, 'invalid proposal'):
                di.main()
            apply.assert_not_called()

    def test_api_check_works_with_no_backlog_and_never_generates(self):
        with patch.object(di, 'clean'), patch.object(di, 'next_task') as task, patch.object(di, 'call_api', return_value={'ok': True}) as request, patch.object(di.sys, 'argv', ['daily', '--check-api', '--model', 'fixture']):
            di.main()
            task.assert_not_called()
            body = request.call_args.args[0]
            self.assertEqual(body['model'], 'fixture')
            self.assertFalse(body['store'])
            self.assertEqual(body['input'], 'Return the JSON object {"ok":true}.')

    def test_rate_limit_respects_retry_after_then_returns_proposal(self):
        with patch.object(di.urllib.request, 'build_opener') as opener, patch.object(di.time, 'sleep') as sleep:
            opener.return_value.open.side_effect = [self.failure(header='12'), self.success()]
            self.assertEqual(di.call_api({}, 'dummy')['summary'], 'ok')
            self.assertEqual(opener.return_value.open.call_count, 2)
            sleep.assert_called_once_with(12)

    def test_retries_are_bounded_with_backoff_and_jitter(self):
        with patch.object(di.urllib.request, 'build_opener') as opener, patch.object(di.time, 'sleep') as sleep, patch.object(di.random, 'uniform', return_value=0.5):
            opener.return_value.open.side_effect = [self.failure('slow_down') for _ in range(3)]
            with self.assertRaisesRegex(di.ImprovementError, 'Bounded retries exhausted'):
                di.call_api({}, 'dummy')
            self.assertEqual(opener.return_value.open.call_count, 3)
            self.assertEqual([c.args[0] for c in sleep.call_args_list], [2.5, 4.5])

    def test_unknown_malformed_and_auth_errors_are_redacted_without_retry(self):
        failures = [self.failure(code='PRIVATE', kind='PRIVATE'), self.failure(payload=b'PRIVATE html'),
                    self.failure(payload=b'{"error":[]}'), self.failure(payload=b'[]'),
                    self.failure(code=['PRIVATE'], kind={'PRIVATE': 'data'}),
                    self.failure(status=401), self.failure(status=403)]
        for error in failures:
            with self.subTest(status=error.code), patch.object(di.urllib.request, 'build_opener') as opener, patch.object(di.time, 'sleep') as sleep:
                opener.return_value.open.side_effect = error
                with self.assertRaises(di.ImprovementError) as caught:
                    di.call_api({}, 'dummy')
                self.assertNotIn('PRIVATE', str(caught.exception))
                self.assertEqual(opener.return_value.open.call_count, 1)
                sleep.assert_not_called()

    def test_long_or_invalid_retry_after_stops_without_early_retry(self):
        for header in ('3600', 'PRIVATE invalid', 'nan', 'inf'):
            with self.subTest(header=header), patch.object(di.urllib.request, 'build_opener') as opener, patch.object(di.time, 'sleep') as sleep:
                opener.return_value.open.side_effect = self.failure(header=header)
                with self.assertRaisesRegex(di.ImprovementError, 'safe retry budget') as caught:
                    di.call_api({}, 'dummy')
                self.assertNotIn('PRIVATE', str(caught.exception))
                sleep.assert_not_called()
                self.assertEqual(opener.return_value.open.call_count, 1)

    def test_retry_after_http_date(self):
        with patch.object(di.time, 'time', return_value=0):
            self.assertEqual(di.retry_delay('Thu, 01 Jan 1970 00:00:30 GMT', 1), 30)

    def test_retries_share_request_timeout_budget(self):
        with patch.object(di.urllib.request, 'build_opener') as opener, patch.object(di.time, 'sleep') as sleep, patch.object(di.time, 'monotonic', side_effect=[0, 1, 175]):
            opener.return_value.open.side_effect = self.failure(header='10')
            with self.assertRaisesRegex(di.ImprovementError, 'safe retry budget'):
                di.call_api({}, 'dummy')
            self.assertEqual(opener.return_value.open.call_args.kwargs['timeout'], 179)
            sleep.assert_not_called()


if __name__ == '__main__':
    unittest.main()
