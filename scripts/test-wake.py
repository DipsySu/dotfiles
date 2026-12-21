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

    def expire(mode):
        wake.time.time.side_effect = [0, 1, 6]
        wake.keep(mode, 6)

    expire("start")
    assert changes == [0.0, 0.65] and not wake.ORIGINAL.exists()
    assert "-d" in wake.sp.Popen.call_args.args[0]

    changes.clear()
    expire("on")
    expire("off")
    assert not changes and "-d" not in wake.sp.Popen.call_args.args[0]
    assert wake.sp.run.call_args.args[0] == ["/usr/bin/pmset", "displaysleepnow"]

    # Simulate a worker killed before it could restore the original level.
    wake.save(wake.ORIGINAL, 0.65)
    with redirect_stdout(StringIO()):
        assert wake.main("stop") == 0
    assert changes == [0.65] and not wake.ORIGINAL.exists()

    wake.Backlight.side_effect = RuntimeError("no built-in display")
    expire("start")
    assert wake.READY.read_text().startswith("仅亮屏，未调暗内屏")
    assert not wake.ORIGINAL.exists()

    wake.Backlight.reset_mock()
    wake.sp.run.side_effect = subprocess.CalledProcessError(1, "rundesk")
    try:
        wake.main("start")
    except subprocess.CalledProcessError:
        pass
    else:
        raise AssertionError("wake ignored unavailable RustDesk")
    wake.Backlight.assert_not_called()

print("PASS: wake brightness, recovery, modes and fallback")
