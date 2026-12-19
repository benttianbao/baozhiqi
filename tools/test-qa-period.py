"""Synthetic cases only. No ADB calls."""
from datetime import datetime
from pathlib import Path
import runpy
import unittest

module = runpy.run_path(str(Path(__file__).with_name('check-qa-period.py')))
read_job, candidate = module['read_job'], module['candidate']
prior = dict(observed='2026-01-01T18:00:00', earliest='2026-01-02T10:00:00',
             latest_file='baozhiqi_20260101_165900_000.bzq')
dump = """  JOB #u0a1/8701: abc com.local.expiry.qa/com.local.expiry.ScheduledBackup
    PERIODIC: interval=+1d0h0m0s0ms flex=+1d0h0m0s0ms
    PERSISTED
    Run time: earliest=+16h0m0s0ms, latest=+1d16h0m0s0ms, original latest=+1d16h0m0s0ms
    Last successful run: 2026-01-01 10:00:00
"""
now = datetime.fromisoformat(prior['observed'])


class PeriodTest(unittest.TestCase):
    def test_qa_scope(self):
        other = dump.replace('expiry.qa/', 'expiry/').replace('10:00:00', '11:00:00')
        job = read_job(other + dump + other, now)
        self.assertEqual(job['earliest'], prior['earliest'])
        self.assertEqual(job['latest'], '2026-01-03T10:00:00')
        self.assertEqual(job['last_success'], '2026-01-01T10:00:00')
        for data in (other, dump + dump, dump.replace('PERSISTED', ''), dump.replace('1d', '7d')):
            with self.assertRaises(ValueError):
                read_job(data, now)

    def test_new_matching_file_only(self):
        job = dict(last_success='2026-01-02T10:00:02')
        name = 'baozhiqi_20260102_100001_210.bzq'
        manual = 'baozhiqi_20260102_110000_000.bzq'
        self.assertEqual(candidate(prior, job, [name, manual]), name)
        self.assertIsNone(candidate(prior, job, [manual, prior['latest_file']]))
        self.assertIsNone(candidate(prior, job, ['../' + name, name + '.tmp']))
        self.assertIsNone(candidate(prior, dict(last_success=None), [name]))

    def test_early_run_is_not_a_period(self):
        job = dict(last_success='2026-01-02T09:59:59')
        self.assertIsNone(candidate(prior, job, ['baozhiqi_20260102_095959_100.bzq']))


if __name__ == '__main__':
    unittest.main()
