# SPDX-License-Identifier: GPL-3.0-only
# Copyright (C) 2026 Linux-to-Windows Dual Boot Guardian contributors
import importlib.util
import json
from pathlib import Path
import sys
import tempfile
import unittest
from unittest.mock import patch

source = Path(__file__).resolve().parents[1] / 'linux' / 'guardian.py'
spec = importlib.util.spec_from_file_location('guardian', source)
g = importlib.util.module_from_spec(spec)
sys.modules[spec.name] = g
spec.loader.exec_module(g)

LINUX = '11111111-2222-3333-4444-555555555555'
WINDOWS = 'aaaaaaaa-bbbb-cccc-dddd-eeeeeeeeeeee'
FIXTURE = f"""BootCurrent: 000A
Timeout: 1 seconds
BootOrder: 0000,000A,000B,0009
Boot0000* Windows Boot Manager\tHD(3,GPT,{WINDOWS},0x1000,0x100000)/\\EFI\\MICROSOFT\\BOOT\\BOOTMGFW.EFI57494e
Boot000A* ExampleLinux\tHD(1,GPT,{LINUX},0x1000,0x96000)/\\EFI\\ExampleLinux\\grubx64.efi
Boot000B* UEFI OS\tHD(1,GPT,{LINUX},0x1000,0x96000)/File(\\EFI\\BOOT\\BOOTX64.EFI)0000424f
Boot000C  Old Linux\tHD(1,GPT,{LINUX},0x1000,0x96000)/\\EFI\\ExampleLinux\\grubx64.efi
Boot0009* Network\tPciRoot(0x0)/MAC(001122334455,0x1)
"""

class GuardianTests(unittest.TestCase):
    def setUp(self):
        self.fw = g.parse_firmware(FIXTURE)
        self.cfg = g.configure(self.fw, ['000A','000B'], '0000')

    def test_parse_paths_and_guids(self):
        self.assertEqual(self.fw.current, '000A')
        self.assertEqual(self.fw.entries[0].partition_guid, WINDOWS)
        self.assertEqual(self.fw.entries[0].loader_path, r'\EFI\MICROSOFT\BOOT\BOOTMGFW.EFI')
        self.assertEqual(self.fw.entries[2].loader_path, r'\EFI\BOOT\BOOTX64.EFI')
        self.assertFalse(self.fw.entries[3].active)
        self.assertIsNone(self.fw.entries[4].partition_guid)

    def test_restore_and_preserve_network(self):
        self.assertEqual(g.plan(self.fw, self.cfg), ('000A','000B','0000','0009'))

    def test_idempotence(self):
        correct = g.parse_firmware(FIXTURE.replace('0000,000A,000B,0009', '000A,000B,0000,0009'))
        self.assertEqual(g.plan(correct, self.cfg), correct.order)

    def test_renumbering(self):
        renumbered = g.parse_firmware(FIXTURE.replace('000A', '0042').replace('000B', '0043'))
        self.assertEqual(g.plan(renumbered, self.cfg), ('0042','0043','0000','0009'))

    def test_missing_primary_fallback_survives(self):
        fw = g.Firmware(('0000','000B','0009'), '0000', tuple(e for e in self.fw.entries if e.number != '000A'))
        self.assertEqual(g.plan(fw, self.cfg), ('000B','0000','0009'))

    def test_no_linux_fails_closed(self):
        fw = g.Firmware(('0000','0009'), '0000', tuple(e for e in self.fw.entries if e.partition_guid != LINUX))
        with self.assertRaisesRegex(ValueError, 'No active configured Linux'):
            g.plan(fw, self.cfg)

    def test_wrong_partition_not_promoted(self):
        fw = g.parse_firmware(FIXTURE.replace(LINUX, '99999999-2222-3333-4444-555555555555'))
        with self.assertRaises(ValueError):
            g.plan(fw, self.cfg)

    def test_missing_active_from_order_can_be_restored(self):
        fw = g.Firmware(('0000','0009'), '0000', self.fw.entries)
        self.assertEqual(g.plan(fw, self.cfg), ('000A','000B','0000','0009'))

    def test_duplicate_selectors_rejected(self):
        bad = {**self.cfg, 'linux': [self.cfg['linux'][0], self.cfg['linux'][0]]}
        with self.assertRaisesRegex(ValueError, 'Duplicate'):
            g.validate_config(bad)

    def test_failed_parse(self):
        with self.assertRaises(ValueError):
            g.parse_firmware('BootCurrent: 0000\nBootOrder: invalid')

    def test_dry_run_never_executes_write(self):
        with tempfile.TemporaryDirectory() as d:
            p = Path(d) / 'config.json'
            p.write_text(json.dumps(self.cfg))
            with patch.object(g, 'read_firmware', return_value=self.fw), patch.object(g.subprocess, 'run') as write:
                self.assertEqual(g.main(['check','--config',str(p)]), 0)
                write.assert_not_called()

    def test_race_aborts_write(self):
        with tempfile.TemporaryDirectory() as d:
            p = Path(d) / 'config.json'
            p.write_text(json.dumps(self.cfg))
            changed = g.Firmware(('0009','0000','000A','000B'), self.fw.current, self.fw.entries)
            with patch.object(g, 'read_firmware', side_effect=[self.fw, changed]), patch.object(g.subprocess, 'run') as write:
                self.assertEqual(g.main(['check','--config',str(p),'--apply']), 1)
                write.assert_not_called()

if __name__ == '__main__':
    unittest.main()
