#!/bin/sh
set -eu

main() {
    if [ "$#" -ne 1 ]; then
        printf 'Usage: %s VERSION\n' "$0" >&2
        exit 2
    fi
    case $1 in
        ''|*[!A-Za-z0-9._-]*)
            printf 'Expected a bundle version such as 0.1.0.\n' >&2
            exit 2
            ;;
    esac

    umask 077
    root="$HOME/harbor-results"
    mkdir -p -- "$root"
    results=$(mktemp -d "$root/harbor-$1-$(date -u +%Y%m%dT%H%M%SZ).XXX")
    trap 'rm -r -- "$results"' EXIT
    trap 'exit 1' HUP INT TERM

    # Check the transfer before extracting so a failed kubectl cannot look successful.
    kubectl exec -n harbor deployment/harbor-runner -c harbor -- \
        tar -C /home/harbor -cf - jobs > "$results/jobs.tar"
    tar -xf "$results/jobs.tar" -C "$results"
    rm -- "$results/jobs.tar"
    if [ ! -d "$results/jobs" ] || [ -z "$(find "$results/jobs" -type f -print -quit)" ]; then
        printf 'No job files found. Run the benchmark first.\n' >&2
        exit 1
    fi

    trap - EXIT HUP INT TERM
    printf 'Saved Harbor results to %s\n' "$results"
    find "$results/jobs" -name reward.txt -type f -print -exec cat {} \;
}

main "$@"
