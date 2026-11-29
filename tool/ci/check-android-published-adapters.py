#!/usr/bin/env python3
"""Binary-compatibility check: published adapter AARs against tugboat-android.

A published adapter (tugboat-okhttp 0.1.0, 0.1.1, ...) is compiled against the
`com.tugboat.android` classes of an older tugboat-android and asks only for a
minimum version, so an app can pair it with a newer tugboat-android. Every
member of tugboat-android that an adapter's bytecode references must therefore
still exist with the same descriptor, or the call fails with NoSuchMethodError
(the adapter's own `catch (Throwable)` then hides it and records nothing).
Kotlin default arguments are the usual trap: adding a defaulted parameter to a
public function changes the synthetic `name$default` method.

Usage: check-android-published-adapters.py <tugboat-android classes dir or jar>
                                           <adapter.aar> [<adapter.aar> ...]

Needs `javap` (any JDK). Exit 1 and a list of the missing members on failure.
"""
import os
import re
import subprocess
import sys
import tempfile
import zipfile

PACKAGE = "com/tugboat/android/"
REF = re.compile(r"(?:Method|InterfaceMethod|Field)\s+(com/tugboat/android/[\w/$]+)\.([\w$<>]+):(\S+)")


def javap(args):
    return subprocess.run(["javap", *args], check=True, capture_output=True, text=True).stdout


def adapter_classes(aar, workdir):
    with zipfile.ZipFile(aar) as z:
        jar = os.path.join(workdir, os.path.basename(aar) + ".jar")
        with open(jar, "wb") as out:
            out.write(z.read("classes.jar"))
    with zipfile.ZipFile(jar) as z:
        return jar, [n[:-6] for n in z.namelist() if n.endswith(".class")]


def references(jar, classes):
    found = set()
    for cls in classes:
        for line in javap(["-c", "-p", "-cp", jar, cls.replace("/", ".")]).splitlines():
            match = REF.search(line)
            if match and match.group(1) not in classes:
                found.add(match.groups())
    return found


def members(classpath, cls):
    """{(name, descriptor)} of a class, constructors as <init>."""
    simple = cls.split("/")[-1].split("$")[-1]
    out, pending = set(), None
    for line in javap(["-p", "-s", "-cp", classpath, cls.replace("/", ".")]).splitlines():
        text = line.strip()
        if text.startswith("descriptor:") and pending:
            out.add((pending, text.split(":", 1)[1].strip()))
            pending = None
        elif text.endswith(";") and not text.startswith(("Compiled", "descriptor", "Signature")):
            head = text.split("(")[0].split()[-1] if "(" in text else text[:-1].split()[-1]
            pending = "<init>" if head.split(".")[-1] == simple and "(" in text else head
    return out


def main(argv):
    if len(argv) < 3:
        print(__doc__)
        return 2
    classpath, aars = argv[1], argv[2:]
    missing = []
    with tempfile.TemporaryDirectory() as work:
        cache = {}
        for aar in aars:
            jar, classes = adapter_classes(aar, work)
            refs = references(jar, set(classes))
            for cls, name, descriptor in sorted(refs):
                if cls not in cache:
                    try:
                        cache[cls] = members(classpath, cls)
                    except subprocess.CalledProcessError:
                        cache[cls] = set()
                if (name, descriptor) not in cache[cls]:
                    missing.append(f"{os.path.basename(aar)}: {cls.replace('/', '.')}.{name}{descriptor}")
            print(f"{os.path.basename(aar)}: {len(refs)} references into {PACKAGE.replace('/', '.')}")
    if missing:
        print("\nMissing from the new tugboat-android (binary break):")
        print("\n".join("  " + m for m in missing))
        return 1
    print("ok: every referenced member exists with the same descriptor")
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
