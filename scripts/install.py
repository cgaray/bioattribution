#!/usr/bin/env python
from __future__ import print_function

import getpass
import os
import stat
import subprocess
import sys

try:
    read_input = raw_input  # Python 2
except NameError:
    read_input = input  # Python 3

PATH_KEYS = ("biosamplefilepath", "bioprojectfilepath", "idMapDir", "scriptpath", "javapath")


def getproperty(var, check_file, secret=False):
    """Prompt until the user confirms a value.

    check_file: 0 = any value, 1 = directory that is created if missing,
                2 = directory that must already exist.
    """
    while True:
        make = False
        append = ""
        if secret:
            parm = getpass.getpass(var + ":")
        else:
            parm = read_input(var + ":").strip()
        if "\n" in parm or "\r" in parm:
            print("Value must be on a single line.")
            continue
        if check_file == 1 and not os.path.isdir(parm):
            append = parm + " does not exist and will be created if you confirm."
            make = True
        if check_file == 2 and not os.path.isdir(parm):
            print(parm + " does not exist.  It should correspond to a directory that was created during the unzip.")
            continue
        shown = "********" if secret else parm
        confirm_string = read_input("You entered " + shown + ".  " + append + "\nIs this correct? (Y or N)")
        if confirm_string.strip().lower() == "y":
            break
    if make:
        os.makedirs(parm)
    if check_file:
        parm = os.path.abspath(parm)
    return parm


def escape_property(value):
    """Escape a value for java.util.Properties, which treats backslashes as escapes."""
    return value.replace("\\", "\\\\")


def main():
    script_dir = os.path.dirname(os.path.abspath(__file__))
    os.chdir(script_dir)

    filename = "config.properties"
    if os.path.isfile(filename):
        if os.path.isfile(filename + ".bak"):
            print("No backup can be made. Please rm " + filename + ".bak and retry")
            sys.exit(1)
        os.rename(filename, filename + ".bak")

    values = [
        ("biosamplefilepath", getproperty("Please select where the biosample will be downloaded", 1)),
        ("bioprojectfilepath", getproperty("Please select where the bioproject will be downloaded", 1)),
        ("idMapDir", getproperty("Please select directory where the mapping between Samples and Projects will go", 1)),
        ("scriptpath", getproperty("Please select where the scripts are", 2)),
        ("javapath", getproperty("Please select where the JAVA directory is\nShould not include biosampleparser/ directory", 2)),
        ("SERVERNAME", getproperty("Please enter the server where postgres is", 0)),
        ("DATABASE_NAME", getproperty("Please enter the name of the database", 0)),
        ("USERNAME", getproperty("Please enter username of the database", 0)),
        ("PASSWORD", getproperty("Please enter the username's password", 0, secret=True)),
    ]

    # The file holds the database password, so only the owner may read it.
    fd = os.open(filename, os.O_WRONLY | os.O_CREAT | os.O_TRUNC, stat.S_IRUSR | stat.S_IWUSR)
    with os.fdopen(fd, "w") as f:
        for key, value in values:
            if key in PATH_KEYS and "\\" in value:
                print("Paths may not contain backslashes: " + value)
                sys.exit(1)
            f.write(key + "=" + escape_property(value) + "\n")

    print("Cleaning scripts syntax")
    subprocess.call("dos2unix *.sh *.awk", shell=True)

    print("Making scripts executable")
    subprocess.call("chmod +x *.sh", shell=True)

    print("Building Java files")
    if subprocess.call(["./BuildJava.sh"]) != 0:
        print("Building the Java code failed.")
        sys.exit(1)


if __name__ == "__main__":
    main()
