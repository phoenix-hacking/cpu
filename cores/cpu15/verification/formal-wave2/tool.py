"""Portable, source-bound entry points for the pinned YoWASP package."""
import sys


def main():
    role = sys.argv.pop(1)
    if role == 'yosys':
        from yowasp_yosys import _run_yosys_argv
        return _run_yosys_argv()
    if role == 'smtbmc':
        from yowasp_yosys import _run_yosys_smtbmc_argv
        return _run_yosys_smtbmc_argv()
    raise SystemExit('unknown formal tool role')


if __name__ == '__main__':
    raise SystemExit(main())
