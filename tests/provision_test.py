"""Exercise boot provisioning with stripped permissions and Android command failures."""
import json
import os
from pathlib import Path
import subprocess
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[1]
SCRIPT = ROOT / 'rom-overlay/emu13/vendor/bin/androcore-provision'


class ProvisionTests(unittest.TestCase):
    def run_provision(self, fail_at=0, repeats=1, user_settings_exit=None):
        with tempfile.TemporaryDirectory() as directory:
            work = Path(directory)
            script = work / 'provision'
            script.write_text(SCRIPT.read_text().replace('/data/local/tmp', str(work / 'state')))
            if user_settings_exit is not None:
                settings = work / 'user-settings'
                settings.write_text(f'#!/bin/sh\nexit {user_settings_exit}\n')
                settings.chmod(0o644)
                script.write_text(script.read_text().replace(
                    '/vendor/bin/androcore-user-settings', str(settings)).replace('/system/bin/sh', '/bin/sh'))
            script.chmod(0o644)  # Installed iOS resources need not be executable.
            command = work / 'cmd'
            command.write_text('''#!/usr/bin/env python3
import json, os, sys
from pathlib import Path
path = Path(os.environ['CALLS'])
with path.open('a') as output:
    output.write(json.dumps(sys.argv[1:]) + '\\n')
sys.exit(7 if len(path.read_text().splitlines()) == int(os.environ['FAIL_AT']) else 0)
''')
            command.chmod(0o755)
            calls = work / 'calls'
            env = dict(os.environ, PATH=f'{work}:{os.environ["PATH"]}',
                       CALLS=str(calls), FAIL_AT=str(fail_at))
            for _ in range(repeats):
                result = subprocess.run(['sh', str(script)], env=env,
                                        capture_output=True, text=True)
            return result, [json.loads(line) for line in calls.read_text().splitlines()]

    def test_setup_finishes_and_reaches_home_on_repeated_boot(self):
        result, calls = self.run_provision(repeats=2)
        self.assertEqual(result.returncode, 0, result.stderr)
        expected = [
            ['settings', 'put', 'global', 'device_provisioned', '1'],
            ['settings', '--user', '0', 'put', 'secure', 'user_setup_complete', '1'],
            ['package', 'disable-user', '--user', '0', 'com.android.sdksetup'],
            ['activity', 'start-activity', '--user', '0', '-a',
             'android.intent.action.MAIN', '-c', 'android.intent.category.HOME'],
        ]
        self.assertEqual(calls, expected + [expected[-1]])
        self.assertIn('setup complete', result.stdout)

    def test_failed_setup_does_not_report_success_or_launch_home(self):
        for failure in range(1, 5):
            with self.subTest(failure=failure):
                result, calls = self.run_provision(fail_at=failure)
                self.assertEqual(result.returncode, 7)
                self.assertEqual(len(calls), failure)
                self.assertNotIn('setup complete', result.stdout)

    def test_user_settings_run_without_blocking_home_on_failure(self):
        for status in [0, 1]:
            with self.subTest(status=status):
                result, calls = self.run_provision(user_settings_exit=status)
                self.assertEqual(result.returncode, 0, result.stderr)
                self.assertEqual(calls[-1][0:2], ['activity', 'start-activity'])
                self.assertIn('HOME requested', result.stdout)
                self.assertIn('settings applied' if status == 0 else 'some saved settings failed', result.stdout)


if __name__ == '__main__':
    unittest.main()
