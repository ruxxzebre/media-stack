#!/bin/sh
# Certificates for the optional HTTPS addresses (https://sonarr.<domain> and so on). Runs in a
# one-shot container, `docker compose run --rm certs <command> <domain>` (install.ps1 and CI), with
# the install folder's https\ at /out. Caddy reads the same folder at /https.
#
#   local DOMAIN        make a certificate authority that can only vouch for names under DOMAIN,
#                       issue the site certificate with it, and throw the authority's key away
#   own DOMAIN          check the certificate and key the user brought (new-cert.pem, new-key.pem
#                       in /out) and put them in place; nothing is trusted on the computer
#   check DOMAIN SECS   succeed when cert.pem and key.pem cover every name for SECS seconds more
#
# CERTS_TEST_OUTSIDE (tests only): space-separated subjectAltName values, such as
# "DNS:sonarr.example.com IP:127.0.0.1". `local` also signs one certificate for each, while the
# authority's key still exists, so a test can show that clients refuse them.
set -eu

out=/out
apps='jellyfin sonarr radarr prowlarr qbittorrent'
# The longest validity Apple devices accept (825 days), in case the authority is copied to one.
days=825

fail() {
	echo "$*" >&2
	exit 1
}

check_domain() {
	# install.ps1 checks the domain too; this keeps anything else out of the files written here.
	case $1 in
	'' | *[!a-z0-9.-]*) fail "Not a domain name: $1" ;;
	esac
	printf '%s\n' "$1" | grep -Eqx '([a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?\.)+[a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?' ||
		fail "Not a domain name: $1"
}

hand_over() {
	# The files belong to whoever owns the folder (the runner in CI; on Windows this does nothing).
	chown "$(stat -c %u:%g "$out")" "$@" 2>/dev/null || true
}

write_sites() {
	{
		echo "# Written by caddy/certs.sh for $domain. Caddy serves these on 127.0.0.1 only."
		for app in $apps; do
			printf 'https://%s.%s {\n\ttls /https/cert.pem /https/key.pem\n\timport %s\n}\n' "$app" "$domain" "$app"
		done
	} >"$out/sites.caddy.new"
	chmod 644 "$out/sites.caddy.new"
	hand_over "$out/sites.caddy.new"
	mv -f "$out/sites.caddy.new" "$out/sites.caddy"
}

check_pair() {
	cert=$1 key=$2 seconds=$3
	[ -s "$cert" ] || fail 'There is no certificate file.'
	[ -s "$key" ] || fail 'There is no key file.'
	openssl x509 -in "$cert" -noout 2>/dev/null || fail 'The certificate file is not a PEM certificate.'
	openssl pkey -in "$key" -passin pass: -noout 2>/dev/null ||
		fail 'The key file is not a PEM private key, or it has a password (Caddy needs it without one).'
	[ "$(openssl x509 -in "$cert" -noout -pubkey)" = "$(openssl pkey -in "$key" -passin pass: -pubout)" ] ||
		fail 'The key does not belong to the certificate.'
	for app in $apps; do
		openssl x509 -in "$cert" -noout -checkhost "$app.$domain" | grep -q 'does match' ||
			fail "The certificate does not cover $app.$domain."
	done
	openssl x509 -in "$cert" -noout -checkend "$seconds" >/dev/null ||
		fail "The certificate has expired or expires within $((seconds / 86400)) days."
}

make_local() {
	umask 077
	# /tmp is a tmpfs (docker-compose.yml): the authority's key is only ever in memory, and goes
	# with the container.
	work=$(mktemp -d)
	trap 'rm -rf "$work"' EXIT
	san=''
	for app in $apps; do san="$san${san:+,}DNS:$app.$domain"; done
	cat >"$work/openssl.cnf" <<CNF
[req]
distinguished_name = dn
prompt = no
[dn]
CN = unused
[v3_ca]
basicConstraints = critical, CA:TRUE, pathlen:0
keyUsage = critical, keyCertSign, cRLSign
extendedKeyUsage = serverAuth
nameConstraints = critical, permitted;DNS:$domain, excluded;IP:0.0.0.0/0.0.0.0, excluded;IP:::/::
subjectKeyIdentifier = hash
[v3_leaf]
basicConstraints = critical, CA:FALSE
keyUsage = critical, digitalSignature
extendedKeyUsage = serverAuth
subjectAltName = $san
subjectKeyIdentifier = hash
authorityKeyIdentifier = keyid
CNF
	openssl genpkey -algorithm EC -pkeyopt ec_paramgen_curve:P-256 -out "$work/ca.key"
	openssl req -x509 -new -key "$work/ca.key" -config "$work/openssl.cnf" -extensions v3_ca -sha256 \
		-days $((days + 1)) -subj "/O=media-stack/CN=media-stack CA for $domain $(date -u +%Y-%m-%d)" \
		-out "$work/ca.pem"
	openssl genpkey -algorithm EC -pkeyopt ec_paramgen_curve:P-256 -out "$work/key.pem"
	openssl req -new -key "$work/key.pem" -config "$work/openssl.cnf" -subj "/CN=jellyfin.$domain" \
		-out "$work/site.csr"
	openssl x509 -req -in "$work/site.csr" -CA "$work/ca.pem" -CAkey "$work/ca.key" -sha256 \
		-set_serial "0x$(openssl rand -hex 16)" -days $days -extfile "$work/openssl.cnf" -extensions v3_leaf \
		-out "$work/cert.pem"
	i=0
	for name in ${CERTS_TEST_OUTSIDE:-}; do
		i=$((i + 1))
		printf 'basicConstraints = critical, CA:FALSE\nextendedKeyUsage = serverAuth\nsubjectAltName = %s\n' "$name" >"$work/outside.cnf"
		openssl x509 -req -in "$work/site.csr" -CA "$work/ca.pem" -CAkey "$work/ca.key" -sha256 \
			-set_serial "0x$(openssl rand -hex 16)" -days 1 -extfile "$work/outside.cnf" -out "$out/outside-$i.pem"
		chmod 644 "$out/outside-$i.pem"
		hand_over "$out/outside-$i.pem"
	done
	rm -f "$work/ca.key"

	openssl verify -CAfile "$work/ca.pem" -purpose sslserver -verify_hostname "sonarr.$domain" "$work/cert.pem" >/dev/null ||
		fail 'The new certificate does not verify.'
	for file in ca.pem cert.pem key.pem; do
		cp "$work/$file" "$out/$file.new"
		hand_over "$out/$file.new"
	done
	chmod 644 "$out/ca.pem.new" "$out/cert.pem.new"
	chmod 600 "$out/key.pem.new"
	for file in ca.pem cert.pem key.pem; do mv -f "$out/$file.new" "$out/$file"; done
	rm -f "$out/new-cert.pem" "$out/new-key.pem"
	write_sites
	echo "Made a certificate for $domain, valid for $days days, and destroyed the authority's key."
}

make_own() {
	# Whatever happens, the copies install.ps1 made go; the files in use change only on success.
	trap 'rm -f "$out/new-cert.pem" "$out/new-key.pem"' EXIT
	check_pair "$out/new-cert.pem" "$out/new-key.pem" 86400
	openssl x509 -in "$out/new-cert.pem" -noout -checkend $((21 * 86400)) >/dev/null ||
		echo 'Note: this certificate expires within 21 days.'
	chmod 644 "$out/new-cert.pem"
	chmod 600 "$out/new-key.pem"
	hand_over "$out/new-cert.pem" "$out/new-key.pem"
	mv -f "$out/new-cert.pem" "$out/cert.pem"
	mv -f "$out/new-key.pem" "$out/key.pem"
	rm -f "$out/ca.pem"
	write_sites
	echo "Using your certificate for $domain."
}

command=${1:-}
domain=${2:-}
check_domain "$domain"
[ -d "$out" ] || fail "No output folder at $out."
case $command in
local) make_local ;;
own) make_own ;;
check)
	check_pair "$out/cert.pem" "$out/key.pem" "${3:-0}"
	[ -s "$out/sites.caddy" ] || fail 'The HTTPS sites file is missing.'
	;;
*) fail "Usage: certs.sh local|own|check DOMAIN [SECONDS]" ;;
esac
