from pathlib import Path
import sys
from subprocess import CalledProcessError, CompletedProcess
import unittest
from unittest.mock import Mock, patch

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "tool" / "benchmark"))
import android_emulator_smoke as smoke


class AndroidEmulatorSmokeTest(unittest.TestCase):
    def test_root_retries_a_transiently_offline_disposable_emulator(self):
        properties = {
            "sys.boot_completed": "1",
            "ro.boot.qemu": "1",
            "ro.kernel.qemu": "1",
            "ro.build.version.sdk": "36",
            "ro.product.cpu.abi": "x86_64",
            "ro.build.type": "userdebug",
        }
        identities = iter(["2000", "2000", "", "0"])
        root_results = iter([(1, "error: device offline"), (0, "")])

        def adb(_binary, *args, check=True, **kwargs):
            if args == ("shell", "id", "-u"):
                return CompletedProcess(args, 0, next(identities), "")
            self.assertEqual(args, ("root",))
            code, message = next(root_results)
            if check and code:
                raise CalledProcessError(code, args, stderr=message)
            return CompletedProcess(args, code, "", message)

        process = Mock()
        process.poll.return_value = None
        with (
            patch.object(smoke, "get_prop", side_effect=lambda _, key: properties[key]),
            patch.object(smoke, "adb_run", side_effect=adb) as calls,
            patch.object(smoke.time, "sleep"),
        ):
            smoke.root_test_device("adb", process)

        self.assertEqual(sum(call.args[1:] == ("root",) for call in calls.call_args_list), 2)
