#!/bin/bash

set -o errexit -o pipefail -o noclobber -o nounset

# -allow a command to fail with !’s side effect on errexit
# -use return value from ${PIPESTATUS[0]}, because ! hosed $?
! getopt --test > /dev/null
if [[ ${PIPESTATUS[0]} -ne 4 ]]; then
    echo 'getopt --test failed in this environment.'
    exit 1
fi

OPTIONS=p:u:h
LONGOPTS=password:,user:,help

# -regarding ! and PIPESTATUS see above
# -temporarily store output to be able to check for errors
# -activate quoting/enhanced mode (e.g. by writing out “--options”)
# -pass arguments only via   -- "$@"   to separate them correctly
! PARSED=$(getopt --options=$OPTIONS --longoptions=$LONGOPTS --name "$0" -- "$@")
if [[ ${PIPESTATUS[0]} -ne 0 ]]; then
    # e.g. return value is 1
    #  then getopt has complained about wrong arguments to stdout
    exit 2
fi
# read getopt’s output this way to handle the quoting right:
eval set -- "$PARSED"

USERNAME=''
PASSWORD=''

function printHelp() {
    me="$(basename "$(test -L "$0" && readlink "$0" || echo "$0")")";
    echo "usage: $me [-u|--user <name>] [-p|--password <password>] <htpasswd file>";
}

while true; do
    case "$1" in
        -u|--user)
            USERNAME="$2"
            shift 2
            ;;
        -p|--password)
            PASSWORD="$2"
            shift 2
            ;;
        -h|--help)
            printHelp
            exit 0
            ;;
        --)
            shift
            break
            ;;
    esac
done

# handle non-option arguments
if [[ $# -ne 1 ]]; then
    echo "$0: A single input file is required."
    exit 4
fi

if [ -z "$USERNAME" ]
then
        echo -n "Username:"
        read -r USERNAME
fi

if [ -z "$PASSWORD" ]
then
        echo -n "Password:"
        read -rs PASSWORD
fi

# The name becomes a directory and a field of the htpasswd file
if [[ ! "$USERNAME" =~ ^[A-Za-z0-9][A-Za-z0-9@._-]*$ ]]; then
    echo "Invalid user name: only letters, digits and @ . _ - are allowed." >&2
    exit 5
fi
if [[ -f "$1" ]] && cut -d: -f1 "$1" | grep -xF -- "$USERNAME" >/dev/null; then
    echo "User $USERNAME already exists in $1." >&2
    exit 6
fi

# SHA-512 crypt, from stdin so the password shows in no process list
HASH="$(printf '%s\n' "$PASSWORD" | openssl passwd -6 -stdin)"

mkdir -p "/application/data/webdav/${USERNAME}"

printf '%s:%s\n' "$USERNAME" "$HASH" >> "$1"
