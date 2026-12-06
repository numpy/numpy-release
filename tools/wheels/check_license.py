#!/usr/bin/env python
"""
check_license.py [MODULE]

Check the presence of a LICENSE.txt in the installed module directory,
and that it appears to contain text prevalent for a NumPy binary
distribution.

"""
import argparse
import os
import pathlib
import re
import sys


def check_text(text, *, require_bundle_notice=True):
    return "Copyright (c)" in text and (
        not require_bundle_notice
        or re.search(
            r"This binary distribution of \w+ also bundles the following software",
            text,
        ) is not None
    )


def main():
    p = argparse.ArgumentParser(usage=__doc__.rstrip())
    p.add_argument("module", nargs="?", default="numpy")
    args = p.parse_args()

    # Drop '' from sys.path
    sys.path.pop(0)

    # Find module path
    __import__(args.module)
    mod = sys.modules[args.module]

    # LICENSE.txt is installed in the .dist-info directory, so find it there
    sitepkgs = pathlib.Path(mod.__file__).parent.parent
    distinfo_path = next(iter(sitepkgs.glob("numpy-*.dist-info")))

    # Check license text
    license_txt = distinfo_path / "licenses" / "LICENSE.txt"
    with open(license_txt, encoding="utf-8") as f:
        text = f.read()

    # macOS Accelerate builds use a system library and hence don't need the
    # bundled licenses for OpenBLAS, LAPACK and libgfortran
    uses_accelerate = (
        sys.platform == "darwin" and os.environ.get("INSTALL_OPENBLAS") == "false"
    )
    ok = check_text(text, require_bundle_notice=not uses_accelerate)
    if not ok:
        print(
            f"ERROR: License text {license_txt} does not contain expected "
            "text fragments\n"
        )
        print(text)
        sys.exit(1)

    sys.exit(0)


if __name__ == "__main__":
    main()
