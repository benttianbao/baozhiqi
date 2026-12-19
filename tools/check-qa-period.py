"""只读检查 USB 实机上的 QA 每日任务与目录。不会启动应用或触发备份。"""
import argparse
from datetime import datetime, timedelta
from hashlib import sha256
from io import BytesIO
import json
from pathlib import Path
import re
import runpy
import subprocess

verify = runpy.run_path(str(Path(__file__).with_name('check-local-backup.py')))['verify']
PACKAGE = 'com.local.expiry.qa'
NAME = r'baozhiqi_(\d{8}_\d{6}_\d{3})\.bzq'


def adb(*args):
    return subprocess.run(['adb', '-d', *args], check=True, stdout=subprocess.PIPE,
                          stderr=subprocess.PIPE, timeout=20).stdout


def shell(*args):
    return adb('shell', *args).decode('utf-8', 'replace').strip()


def window(now, value):
    parts = re.fullmatch(r'\+(?:(\d+)d)?(?:(\d+)h)?(?:(\d+)m)?(?:(\d+)s)?(\d+)ms', value)
    if not parts:
        return None
    d, h, m, s, ms = map(int, parts.groups('0'))
    return (now + timedelta(days=d, hours=h, minutes=m, seconds=s,
                            milliseconds=ms)).isoformat(timespec='seconds')


def read_job(dump, now):
    blocks = re.split(r'(?m)(?=^\s*JOB #\S+/\d+:)', dump)
    jobs = [b for b in blocks if re.match(
        r'\s*JOB #\S+/8701: \S+ com\.local\.expiry\.qa/com\.local\.expiry\.ScheduledBackup\s', b)]
    if len(jobs) != 1:
        raise ValueError('QA job not unique')
    job = jobs[0].split('\n\n')[0]
    times = re.search(r'Run time: earliest=([^,]+), latest=([^,\s]+)', job)
    last = re.search(r'Last successful run: (\d{4}-\d\d-\d\d \d\d:\d\d:\d\d)', job)
    if not (times and re.search(r'(?m)^\s*PERSISTED\s*$', job)
            and 'PERIODIC: interval=+1d0h0m0s0ms ' in job):
        raise ValueError('expected persistent daily schedule')
    return dict(last_success=last[1].replace(' ', 'T') if last else None,
                earliest=window(now, times[1]), latest=window(now, times[2]))


def candidate(previous, job, files):
    # 系统也可能将失败的写入计为任务完成。检查文件与时间，不能仅看最近成功字段。
    if not previous['earliest'] or not job['last_success']:
        return None
    last = datetime.fromisoformat(job['last_success'])
    start = datetime.fromisoformat(previous['earliest'])
    if last < start or last <= datetime.fromisoformat(previous['observed']):
        return None
    for name in sorted(files, reverse=True):
        match = re.fullmatch(NAME, name)
        if not match or name <= previous['latest_file']:
            continue
        created = datetime.strptime(match[1], '%Y%m%d_%H%M%S_%f')
        if start - timedelta(seconds=2) <= created and -1 < (last - created).total_seconds() <= 60:
            return name
    return None


def compare_period(previous, job, files):
    """系统完成记录、文件和恢复测试是三份不同的证据。这里只筛选待回放文件。"""
    if (job['boot'] != previous['boot'] or previous['latest_file'] not in files
            or len(files) < previous['file_count'] or not previous['earliest']
            or job['observed'] < previous['observed']):
        return 'CHECK_BASELINE', None
    last = job['last_success']
    if not last:
        return ('CHECK_BASELINE' if previous['last_success'] else 'PENDING'), None
    if last > job['observed'] or last < (previous['last_success'] or ''):
        return 'CHECK_BASELINE', None
    if last <= previous['observed']:
        return 'PENDING', None
    if last < previous['earliest']:
        return 'EARLY_RUN', None
    match = candidate(previous, job, files)
    if not match:
        return 'MISSING_FILE', None
    if len(files) <= previous['file_count']:
        return 'CHECK_BASELINE', None
    return 'REVIEW', match


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('directory', help='QA directory name under Download')
    parser.add_argument('--baseline', type=Path)
    args = parser.parse_args()
    if not re.fullmatch(r'BZQ-QA-[a-zA-Z0-9-]+', args.directory):
        parser.error('QA directory required')
    folder = '/sdcard/Download/' + args.directory + '/Backup/'
    now = datetime.fromisoformat(shell('date', '+%Y-%m-%dT%H:%M:%S'))
    job = read_job(shell('dumpsys', 'jobscheduler', PACKAGE), now)
    files = [n for n in shell('ls', '-1', folder).splitlines() if re.fullmatch(NAME, n)]
    if not files:
        raise ValueError('no QA backups')
    job.update(observed=now.isoformat(), boot=int(shell('settings', 'get', 'global', 'boot_count')),
               latest_file=max(files), file_count=len(files))
    target = job['latest_file']
    if args.baseline:
        prior = json.loads(args.baseline.read_text(encoding='utf-8-sig'))
        job['reboot_observed'] = job['boot'] > prior['boot']
        job['period'], match = compare_period(prior, job, files)
        target = match or target
    size = int(shell('stat', '-c', '%s', folder + target))
    if not 0 < size <= 64 * 1024 * 1024:
        raise ValueError('unexpected QA sample size')
    raw = adb('exec-out', 'cat', folder + target)
    if len(raw) != size:
        raise ValueError('incomplete read')
    tables, lots, moves, photos = verify(BytesIO(raw))
    job.update(checked_file=target, sha256=sha256(raw).hexdigest(),
               tables=tables, lots=lots, movements=moves, photos=photos)
    print(json.dumps(job, indent=2))


if __name__ == '__main__':
    try:
        main()
    except (OSError, ValueError, TypeError, KeyError, subprocess.SubprocessError):
        raise SystemExit('FAIL check USB, QA schedule, directory, baseline and backup integrity')
