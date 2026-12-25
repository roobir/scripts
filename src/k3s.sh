# Installs the app on k3s or another Kubernetes, or writes the manifests for a GitOps repository.
#   var_output         write the manifests to this file and leave the cluster alone
#   var_namespace      default: the name of the app
#   var_storage_class  default: the one of the cluster
#   var_storage_size   default: per app
#   var_address        address of the load balancer, for kube-vip or MetalLB

PLATFORM=k3s

# A kubectl that was installed apart from k3s does not know its cluster until it is told where to look.
use_k3s_config() {
	local config=${K3S_CONFIG:-/etc/rancher/k3s/k3s.yaml}
	if [ -z "${KUBECONFIG:-}" ] && [ ! -e "${HOME:-/root}/.kube/config" ] && [ -r "$config" ]; then export KUBECONFIG=$config; fi
}
kube() { if command -v kubectl >/dev/null 2>&1; then kubectl "$@"; else k3s kubectl "$@"; fi; }

# in_image COMMAND...: runs a program of the app's image once, as a pod that is removed again.
in_image() {
	kube -n "$var_namespace" run "$APP-setup" --image "$IMAGE:$var_version" --restart Never --rm -i --quiet \
		--pod-running-timeout 5m --command -- "$@"
}

# ports_of_traefik: does Traefik have ports 80 and 443 of every node, as on a fresh k3s? A load balancer with
# addresses of its own, such as MetalLB, gives each service another address, so there it does not matter.
ports_of_traefik() {
	[ -z "${var_output:-}$var_address" ] &&
		[ -n "$(kube -n kube-system get daemonsets -l svccontroller.k3s.cattle.io/svcname=traefik -o name 2>/dev/null)" ]
}

# balancer_address TRIES: the address of the load balancer, if the app uses one. It needs a moment to get it.
balancer_address() {
	local name=$APP found=''
	if [ -n "$var_public_url" ]; then
		has_devices || return 0
		name=$APP-devices
	fi
	for _ in $(seq "$1"); do
		found=$(kube -n "$var_namespace" get service "$name" --ignore-not-found -o 'jsonpath={.status.loadBalancer.ingress[0].ip}')
		if [ -n "$found" ] || [ "$1" = 1 ]; then break; fi
		sleep 2
	done
	printf %s "$found"
}

# The secrets are made once. Later runs leave them alone, so everybody stays signed in.
create_secrets() {
	namespace >"$work/namespace.yaml"
	kube apply -f "$work/namespace.yaml" >/dev/null
	# A new namespace refuses a pod until it has its service account.
	for _ in $(seq 60); do
		if kube -n "$var_namespace" get serviceaccount default >/dev/null 2>&1; then break; fi
		sleep 1
	done
	(umask 077 && app_secrets >"$work/secrets")
	kube -n "$var_namespace" create secret generic "$APP-secrets" --from-env-file "$work/secrets"
}

deploy() {
	manifests >"$work/$APP.yaml"
	# shellcheck disable=SC2086 # these are words of a command
	kube apply ${APPLY_OPTIONS:-} -f "$work/$APP.yaml"
	say "Waiting until $TITLE is ready"
	kube -n "$var_namespace" rollout status "deployment/$APP" --timeout=300s ||
		{ kube -n "$var_namespace" get pods,events >&2 && fail "$TITLE is not ready yet; see above"; }
}

settings() {
	use_windows
	ask var_version "Version" "$VERSION" is_version
	ask var_namespace "Namespace" "$APP" is_name
	var_storage_class=${var_storage_class:-} var_storage_size=${var_storage_size:-$STORAGE} var_address=${var_address:-}
	[[ -z $var_storage_class || $var_storage_class =~ ^[a-z0-9.-]+$ ]] || fail "var_storage_class is not a name"
	[[ $var_storage_size =~ ^[1-9][0-9]*[MGT]i$ ]] || fail "var_storage_size: use a size such as 2Gi"
	is_address_or_empty "$var_address" || fail "var_address is wrong"
	address=$var_address
}

write_file() {
	secrets_elsewhere=1
	settings
	app_questions
	[ -z "${NEEDS_ADDRESS:-}" ] || [ -n "$var_public_url$address" ] || fail "$TITLE needs to know its address: set var_public_url, or var_address"
	manifests >"$work/$APP.yaml"
	cp "$work/$APP.yaml" "$var_output"
	say "Wrote $var_output. Nothing was changed on a cluster"
	if has_secrets; then
		note "Before you apply it, make the Secret $APP-secrets in namespace $var_namespace. It is not in the file:"
		note "$SECRETS_GUIDE"
	fi
}

main() {
	local before
	if [ -n "${var_output:-}" ]; then
		write_file
		return
	fi
	command -v kubectl >/dev/null 2>&1 || command -v k3s >/dev/null 2>&1 || fail "kubectl was not found"
	use_k3s_config
	kube get namespaces >/dev/null || fail "the cluster does not answer; on a k3s server, run this as root"
	settings
	if has_secrets; then secrets_elsewhere=$(kube -n "$var_namespace" get secret "$APP-secrets" --ignore-not-found -o name); fi
	app_questions
	confirm "Install $TITLE $var_version in namespace $var_namespace of $(kube config current-context)?" Install "$(app_summary)"
	if has_secrets && [ -z "$secrets_elsewhere" ]; then create_secrets; fi
	before=${address:-$(balancer_address 1)}
	address=$before
	deploy
	[ -n "$var_address" ] || address=$(balancer_address 15)
	if [ -n "${NEEDS_ADDRESS:-}" ] && [ -z "$var_public_url" ] && { [ -z "$address" ] || [ "$address" != "$before" ]; }; then
		[ -n "$address" ] || fail "$TITLE runs, but the cluster gave it no address; run this again with var_public_url or var_address"
		say "Giving $TITLE its address, $address"
		deploy
	fi
	say "Done. $TITLE runs in namespace $var_namespace"
	app_done "${address:-ADDRESS}" "$(kube -n "$var_namespace" logs "deployment/$APP")"
	[ -z "${secrets_elsewhere:-}" ] || note "The secrets, with the password of the administrator, stayed as they were"
	note "Log:     kubectl -n $var_namespace logs -f deployment/$APP"
	note "Update:  run this installer again with the same answers"
}
