"""Exercise the installed wake source with fake macOS tools and a temporary state."""
from contextlib import redirect_stdout
from importlib.machinery import SourceFileLoader
from importlib.util import module_from_spec, spec_from_loader
from io import StringIO
from pathlib import Path
import subprocess
import sys
import tempfile
from unittest.mock import Mock, MagicMock

sys.dont_write_bytecode = True
source = Path(__file__).resolve().parents[1] / "dot_local/bin/executable_wake"
loader = SourceFileLoader("wake", str(source))
wake = module_from_spec(spec_from_loader(loader.name, loader))
loader.exec_module(wake)

with tempfile.TemporaryDirectory() as tmp:
    wake.ROOT = Path(tmp)
    wake.ORIGINAL = wake.ROOT / "brightness"
    wake.READY = wake.ROOT / "ready"
    wake.sp, wake.signal, wake.threading, wake.time = MagicMock(), Mock(), Mock(), Mock()
    wake.sp.Popen.return_value.__enter__.return_value.pid = 42
    wake.sp.check_output.return_value = "pid 42(caffeinate): PreventUserIdleSystemSleep"
    wake.sp.run.return_value.stdout = ""
    wake.sp.run.return_value.returncode = 1  # no registered launchd job
    wake.threading.Event.return_value.wait.return_value = False
    wake.Backlight = Mock()
    screen = wake.Backlight.return_value
    screen.read.return_value = 0.65
    changes = []

    def set_brightness(value):
        assert float(wake.ORIGINAL.read_text()) == 0.65
        changes.append(value)

    screen.set.side_effect = set_brightness

    def expire():
        wake.time.time.side_effect = [0, 1, 6]
        wake.keep(6)

    expire()
    assert changes == [0.0, 0.65] and not wake.ORIGINAL.exists()
    assert "-d" in wake.sp.Popen.call_args.args[0]
    assert wake.sp.run.call_args.args[0] == [wake.CAFFEINATE, "-u", "-t", "1"]

    # Simulate a worker killed before it could restore the original level.
    changes.clear()
    wake.save(wake.ORIGINAL, 0.65)
    wake.sp.run.reset_mock()
    with redirect_stdout(StringIO()):
        assert wake.main("stop") == 0
        assert wake.main("stop") == 0
    assert all(call.args[0] == [wake.LAUNCHCTL, "list", wake.LABEL]
               for call in wake.sp.run.call_args_list)
    assert changes == [0.65] and not wake.ORIGINAL.exists()

    wake.Backlight.side_effect = RuntimeError("no built-in display")
    expire()
    assert wake.READY.read_text().startswith("仅亮屏，未调暗内屏")
    assert not wake.ORIGINAL.exists()

    wake.Backlight.reset_mock()
    wake.sp.run.side_effect = subprocess.CalledProcessError(1, "rundesk")
    try:
        wake.main("wake")
    except subprocess.CalledProcessError:
        pass
    else:
        raise AssertionError("wake ignored unavailable RustDesk")
    wake.Backlight.assert_not_called()

print("PASS: wake brightness, automatic recovery, idempotent stop and fallback")
