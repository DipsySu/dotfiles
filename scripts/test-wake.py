"""Run the wake lifecycle with a fake clock, backlight and macOS subprocesses."""
from contextlib import redirect_stdout
from importlib.machinery import SourceFileLoader
from importlib.util import module_from_spec, spec_from_loader
from io import StringIO
from pathlib import Path
import plistlib
import subprocess
import sys
import tempfile
from unittest.mock import MagicMock, Mock

sys.dont_write_bytecode = True
source = Path(__file__).resolve().parents[1] / "dot_local/bin/executable_wake"
loader = SourceFileLoader("wake", str(source))
wake = module_from_spec(spec_from_loader(loader.name, loader))
loader.exec_module(wake)

with tempfile.TemporaryDirectory() as tmp, redirect_stdout(StringIO()):
    wake.ROOT = Path(tmp)
    wake.ORIGINAL = wake.ROOT / "brightness"
    wake.READY = wake.ROOT / "ready"
    wake.DEADLINE = wake.ROOT / "deadline"
    wake.sp, wake.signal, wake.threading, wake.time = MagicMock(), Mock(), Mock(), Mock()
    power = wake.sp.Popen.return_value.__enter__.return_value
    power.pid = 42
    power.poll.return_value = None
    wake.sp.check_output.return_value = "pid 42(caffeinate): PreventUserIdleSystemSleep"
    wake.sp.run.return_value.stdout = ""
    wake.sp.run.return_value.returncode = 1  # no registered launchd job
    done = wake.threading.Event.return_value
    done.is_set.return_value = False

    def advance(seconds):
        wake.time.time.return_value += seconds
        return False

    done.wait.side_effect = advance
    wake.Backlight = Mock()
    screen = wake.Backlight.return_value
    screen.read.return_value = 0.65
    changes = []

    def set_brightness(value):
        assert float(wake.ORIGINAL.read_text()) == 0.65
        changes.append(value)
        screen.read.return_value = value

    screen.set.side_effect = set_brightness

    def expire(deadline=6):
        wake.time.time.return_value = 0
        wake.save(wake.DEADLINE, deadline)
        wake.keep()
        assert not wake.DEADLINE.exists()

    expire()
    assert changes == [0.0, 0.65] and not wake.ORIGINAL.exists()
    args = wake.sp.Popen.call_args.args[0]
    assert "-d" in args and args[-2:] == ["-w", str(wake.os.getpid())]
    assert wake.sp.run.call_args.args[0] == [wake.CAFFEINATE, "-u", "-t", "1"]

    # A worker relaunched after a crash must not replace 65% with zero.
    for deadline, expected in [(6, [0.0, 0.65]), (-1, [0.65])]:
        changes.clear()
        screen.read.return_value = 0
        wake.save(wake.ORIGINAL, 0.65)
        expire(deadline)
        assert changes == expected and not wake.ORIGINAL.exists()

    # Renew during an active worker, even just as it reaches the old deadline.
    changes.clear()
    calls = []
    wake.sp.run.return_value.stdout = "  pid = 42\n"
    wake.sp.run.return_value.returncode = 0

    def renew_once(seconds):
        advance(seconds)
        if not calls:
            calls.append(seconds)
            assert wake.main("wake") == 0
            assert float(wake.DEADLINE.read_text()) == seconds + wake.SECONDS
            assert changes == [0.0] and float(wake.ORIGINAL.read_text()) == 0.65
        else:
            wake.time.time.return_value = float(wake.DEADLINE.read_text())
        return False

    done.wait.side_effect = renew_once
    wake.sp.run.reset_mock()
    wake.sp.Popen.reset_mock()
    expire(4)
    assert calls == [4] and changes == [0.0, 0.65]
    assert wake.sp.Popen.call_count == 1
    assert not any(call.args[0][1] in ("bootout", "bootstrap")
                   for call in wake.sp.run.call_args_list if call.args[0][0] == wake.LAUNCHCTL)
    done.wait.side_effect = advance

    # Normal exit must not restart the job. Also check the deployed argv.
    wake.READY.unlink(missing_ok=True)

    def launch(args, **kwargs):
        if args[1] == "bootstrap":
            plist = plistlib.loads(args[3].read_bytes())
            assert plist["RunAtLoad"] and plist["KeepAlive"] == {"SuccessfulExit": False}
            assert plist["ProgramArguments"] == ["/usr/bin/python3", "-I", str(wake.SCRIPT), "_keep"]
            wake.save(wake.READY, "ready")
        return subprocess.CompletedProcess(args, 0, stdout="  pid = 42\n")

    wake.sp.run.side_effect = launch
    assert wake.start() == "ready"

    # stop can recover after a crash even if launchd has already lost the job.
    changes.clear()
    wake.save(wake.ORIGINAL, 0.65)
    wake.sp.run.reset_mock()
    wake.sp.run.side_effect = None
    wake.sp.run.return_value.stdout = ""
    wake.sp.run.return_value.returncode = 1
    assert wake.main("stop") == wake.main("stop") == 0
    assert all(call.args[0] == [wake.LAUNCHCTL, "print", wake.TARGET]
               for call in wake.sp.run.call_args_list)
    assert changes == [0.65] and not wake.ORIGINAL.exists()
    assert not wake.DEADLINE.exists() and not wake.READY.exists()

    wake.Backlight.side_effect = RuntimeError("no built-in display")
    expire()
    assert wake.READY.read_text().startswith("仅亮屏，未调暗内屏")
    assert not wake.ORIGINAL.exists()

    # A lid closed at expiry must not trap both commands in a restore loop.
    # Keep the original level through another offline session and retry later.
    changes.clear()
    wake.save(wake.ORIGINAL, 0.65)
    expire(-1)
    assert not wake.DEADLINE.exists() and float(wake.ORIGINAL.read_text()) == 0.65
    with redirect_stdout(StringIO()) as output:
        assert wake.main("stop") == 0
    assert "原亮度尚未恢复" in output.getvalue()
    assert not wake.READY.exists() and float(wake.ORIGINAL.read_text()) == 0.65
    wake.sp.run.reset_mock()
    expire()
    assert wake.READY.read_text().startswith("仅亮屏，未调暗内屏")
    assert any(call.args[0][0] == wake.CAFFEINATE for call in wake.sp.run.call_args_list)
    assert not changes and float(wake.ORIGINAL.read_text()) == 0.65
    assert wake.main("stop") == 0
    wake.Backlight.side_effect = None
    assert wake.main("stop") == wake.main("stop") == 0
    assert changes == [0.65] and not wake.ORIGINAL.exists()

    # A failed read-back at the end of a successful session is also retryable.
    screen.set.side_effect = [None, RuntimeError("cannot restore brightness")]
    expire()
    assert float(wake.ORIGINAL.read_text()) == 0.65
    screen.set.side_effect = set_brightness
    changes.clear()
    assert wake.main("stop") == 0
    assert changes == [0.65] and not wake.ORIGINAL.exists()

    wake.Backlight.reset_mock()
    wake.sp.run.side_effect = subprocess.CalledProcessError(1, "rundesk")
    try:
        wake.main("wake")
    except subprocess.CalledProcessError:
        pass
    else:
        raise AssertionError("wake ignored unavailable RustDesk")
    wake.Backlight.assert_not_called()

print("PASS: wake renewal, crash recovery, expiry, deferred brightness restore and idempotent stop")
