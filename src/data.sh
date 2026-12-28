#!/usr/bin/env bash
########################################################################################################################
# DATA
# Manage data of local databases
########################################################################################################################
_SC_DATA_SEED_SNAPSHOTS=http://localhost:9200/_snapshot/seed-backup
_SC_DATA_SEED_REPO=/usr/share/opensearch/snapshots
_SC_DATA_HOME="${HOME}/Downloads/Serenditree/local"
_SC_DATA_HOME_SEED="${_SC_DATA_HOME}/backup-seed"
_SC_DATA_HOME_USER="${_SC_DATA_HOME}/backup-user/pgdump"
_SC_DATA_HOME_REMOTE="${HOME}/Downloads/Serenditree/remote"
_SC_DATA_HOME_ARCHIVE="${HOME}/Downloads/Serenditree/archive"

# Creates backups of local databases or fetches the remote backups.
function sc_data_backup() {
    if [[ -z "$_ARG_LOCAL" ]]; then
        sc_data_download
    else
        mkdir -p "$_SC_DATA_HOME_USER"
        sc_data_backup_user
        sc_data_backup_seed
    fi
}

# Restores local databases from local or remote data.
function sc_data_restore() {
    local _home="$_SC_DATA_HOME"
    if [[ -z "$_ARG_LOCAL" ]]; then
        _home="$_SC_DATA_HOME_REMOTE"
        sc_data_download || return 1
    fi
    sc_data_restore_user "${_home}/backup-user/pgdump"
    sc_data_restore_seed "${_home}/backup-seed"
}

########################################################################################################################
# SUB BACKUP
########################################################################################################################
# Creates and exports a backup of root-user using pg_dump.
# shellcheck disable=SC2046
function sc_data_backup_user() {
    sc_heading 1 "Backing up root-user..."
    podman run --rm --name pgdumb $(sc_data_user_pod) --volume "${_SC_DATA_HOME_USER}:/backup:Z" \
        --env PGUSER=postgres \
        --env PGPASSWORD=postgres \
        --env PGDATABASE=serenditree \
        --env PGHOST=root-user \
        localhost/serenditree/root-user:latest \
        sh -c "pg_dump  \
                --data-only \
                --quote-all-identifiers \
                --no-password |
                gzip > /backup/user-backup.gz"
    ls -lsh "${_SC_DATA_HOME_USER}"
}

# Creates and exports a snapshot of root-seed.
function sc_data_backup_seed() {
    sc_heading 1 "Backing up root-seed..."
    local -r _container=$(sc_data_seed_container)

    # Cleanup
    sc_data_seed_curl "$_container" --request DELETE "$_SC_DATA_SEED_SNAPSHOTS" >/dev/null
    podman exec --user root "$_container" sh -c \
        "rm -rf ${_SC_DATA_SEED_REPO} && mkdir ${_SC_DATA_SEED_REPO} && chown 1000:1000 ${_SC_DATA_SEED_REPO}"

    # Register
    sc_data_seed_curl "$_container" \
        --request PUT "$_SC_DATA_SEED_SNAPSHOTS" \
        --data "{\"type\":\"fs\",\"settings\":{\"location\":\"${_SC_DATA_SEED_REPO}\"}}" >/dev/null

    # Snapshot
    local -r _snapshot="seed-backup-$(date +%Y%m%d%H%M)"
    echo "Creating ${_snapshot}..."
    sc_data_seed_curl "$_container" \
        --request PUT "${_SC_DATA_SEED_SNAPSHOTS}/${_snapshot}?wait_for_completion=true" \
        --data '{"indices":"seed-*,garden-*","include_global_state":false}'

    # Export
    rm -rf "$_SC_DATA_HOME_SEED"
    podman cp "${_container}:${_SC_DATA_SEED_REPO}" "$_SC_DATA_HOME_SEED"
    ls -lsh "${_SC_DATA_HOME_SEED}"
}

########################################################################################################################
# SUB RESTORE
########################################################################################################################
# Restores root-user from the pg_dump. Existing data is replaced in a single transaction and kept on failure.
# $1: Directory containing the dump.
# shellcheck disable=SC2046
function sc_data_restore_user() {
    sc_heading 1 "Restoring root-user..."
    local -r _dump=$1
    podman run --rm --name pgrestore $(sc_data_user_pod) \
        --volume "${_dump}:/backup:Z" \
        --volume "${_ST_HOME_TRUNK}/rc/query:/query:ro,z" \
        --env PGUSER=postgres \
        --env PGPASSWORD=postgres \
        --env PGDATABASE=serenditree \
        --env PGHOST=root-user \
        localhost/serenditree/root-user:latest \
        sh -c "gunzip -t /backup/user-backup.gz &&
                gunzip < /backup/user-backup.gz |
                psql \
                    --set ON_ERROR_STOP=1 \
                    --single-transaction \
                    --file /query/user-truncate.sql \
                    --file - >/dev/null &&
                psql --file /query/user-stats.sql"
}

# Restores root-seed from the latest snapshot.
# $1: Directory containing the snapshot repository.
function sc_data_restore_seed() {
    sc_heading 1 "Restoring root-seed..."
    local -r _repo=$1
    local -r _container=$(sc_data_seed_container)

    # Cleanup
    sc_data_seed_curl "$_container" --request DELETE "$_SC_DATA_SEED_SNAPSHOTS" >/dev/null
    podman exec --user root "$_container" rm -rf "$_SC_DATA_SEED_REPO"

    # Import
    podman cp "$_repo" "${_container}:${_SC_DATA_SEED_REPO}"
    podman exec --user root "$_container" chown -R 1000:1000 "$_SC_DATA_SEED_REPO"

    # Register
    sc_data_seed_curl "$_container" \
        --request PUT "$_SC_DATA_SEED_SNAPSHOTS" \
        --data "{\"type\":\"fs\",\"settings\":{\"location\":\"${_SC_DATA_SEED_REPO}\",\"readonly\":true}}" >/dev/null

    # Restore
    local -r _latest=$(
        sc_data_seed_curl "$_container" "${_SC_DATA_SEED_SNAPSHOTS}/_all" |
            jq -r '.snapshots | reverse | .[0].snapshot'
    )
    echo "Restoring ${_latest}..."
    sc_data_seed_curl "$_container" --request DELETE 'http://localhost:9200/seed-*,garden-*'
    sc_data_seed_curl "$_container" \
        --request POST "${_SC_DATA_SEED_SNAPSHOTS}/${_latest}/_restore?wait_for_completion=true" \
        --data '{"indices":"seed-*,garden-*","include_global_state":false}'

    # Result
    echo "Documents restored:"
    for _index in seed garden; do
        echo "${_index}s: $(sc_data_seed_curl "$_container" "http://localhost:9200/${_index}/_count" | jq .count)"
    done
}

########################################################################################################################
# SUB
########################################################################################################################
# Archives previously fetched data and fetches the backup buckets.
function sc_data_download() {
    sc_heading 1 "Fetching remote backups..."

    # Archive
    if [[ -n "$(ls -A "$_SC_DATA_HOME_REMOTE" 2>/dev/null)" ]]; then
        local -r _archive="${_SC_DATA_HOME_ARCHIVE}/remote-$(date +%Y%m%d%H%M%S).tar.gz"
        mkdir -p "$_SC_DATA_HOME_ARCHIVE"
        tar -czf "$_archive" -C "${_SC_DATA_HOME_REMOTE%/*}" "${_SC_DATA_HOME_REMOTE##*/}" || return 1
        rm -rf "$_SC_DATA_HOME_REMOTE"
        echo "Archived previous data to ${_archive}"
    fi

    # Download
    sc_login_aws
    for _bucket in backup-seed backup-user; do
        echo "Fetching serenditree-${_bucket}..."
        mkdir -p "${_SC_DATA_HOME_REMOTE}/${_bucket}"
        aws s3 sync --only-show-errors \
            "s3://serenditree-${_bucket}" \
            "${_SC_DATA_HOME_REMOTE}/${_bucket}" || return 1
    done
    du -sh "$_SC_DATA_HOME_REMOTE"/*
}

# Prints pod coordinates.
function sc_data_user_pod() {
    if [[ -n "$_ARG_COMPOSE" ]]; then
        echo "--pod pod_serenditree --network serenditree_default"
    else
        echo "--pod serenditree"
    fi
}

# Prints the name of the root-seed container.
function sc_data_seed_container() {
    if [[ -n "$_ARG_COMPOSE" ]]; then
        podman ps \
            --filter label=com.docker.compose.project=serenditree \
            --filter label=com.docker.compose.service=root-seed \
            --format '{{.Names}}'
    else
        echo root-seed
    fi
}

# Runs curl inside root-seed.
# $1: Container.
# $@: curl arguments.
function sc_data_seed_curl() {
    local -r _container=$1
    shift
    podman exec "$_container" curl --silent --show-error --header 'Content-Type: application/json' "$@" | jq
}
