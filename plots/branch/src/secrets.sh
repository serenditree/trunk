#!/usr/bin/env bash
########################################################################################################################
# BRANCH SECRETS
# Retrieves secrets for injection during command execution.
########################################################################################################################
_ENV=
_PASS_OIDC="${PASSWORD_STORE_DIR:-$HOME/.password-store}/serenditree/oidc"
find "$_PASS_OIDC" -name '*.gpg' -printf '%P\n' | sed 's/\.gpg$//' | while read -r _ITEM; do
    _COUNTRY="${_ITEM%.*}"
    _COUNTRY="${_COUNTRY^^}"
    # at.url -> SERENDITREE_FENCE_VERIFICATION_PROVIDERS_AT_URL
    _ENV="SERENDITREE_FENCE_VERIFICATION_PROVIDERS_${_COUNTRY}_${_ITEM#*.}"
    echo -n "--env ${_ENV^^}=$(pass serenditree/oidc/${_ITEM}) "
done
