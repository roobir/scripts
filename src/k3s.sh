# Installs the app on k3s or another Kubernetes, or writes the manifests for a GitOps repository.
#   var_output         write the manifests to this file and leave the cluster alone
#   var_namespace      default: the name of the app
#   var_storage_class  default: the one of the cluster
#   var_storage_size   default: per app
#   var_address        address of the load balancer, for kube-vip or MetalLB

# A kubectl that was installed apart from k3s does not know its cluster until it is told where to look.
use_k3s_config() {
	local config=${K3S_CONFIG:-/etc/rancher/k3s/k3s.yaml}
	if [ -z "${KUBECONFIG:-}" ] && [ ! -e "${HOME:-/root}/.kube/config" ] && [ -r "$config" ]; then export KUBECONFIG=$config; fi
}
kube() { if command -v kubectl >/dev/null 2>&1; then kubectl "$@"; else k3s kubectl "$@"; fi; }

# service NAME TYPE KIND...: a Service with the ports of these kinds (web, device).
service() {
	local name=$1 type=$2 host inside protocol kind upper
	shift 2
	printf -- '---\napiVersion: v1\nkind: Service\nmetadata: {name: %s, namespace: %s}\nspec:\n  type: %s\n' "$name" "$var_namespace" "$type"
	if [ "$type" = LoadBalancer ]; then
		# The app has to see who connects, not the address of a node.
		printf '  externalTrafficPolicy: Local\n'
		[ -z "$var_address" ] || printf '  loadBalancerIP: %s\n' "$var_address"
	fi
	printf '  selector: {app: %s}\n  ports:\n' "$APP"
	while read -r host inside protocol kind _; do
		[[ " $* " == *" $kind "* ]] || continue
		upper=$(printf %s "$protocol" | tr '[:lower:]' '[:upper:]')
		printf '    - {name: p%s-%s, port: %s, targetPort: %s, protocol: %s}\n' "$host" "$protocol" "$host" "$inside" "$upper"
	done <<<"$(app_ports)"
}

ingress() {
	local path kind port
	cat <<-YAML
		---
		apiVersion: networking.k8s.io/v1
		kind: Ingress
		metadata: {name: $APP, namespace: $var_namespace}
		spec:
		  rules:
		    - host: ${var_public_url#https://}
		      http:
		        paths:
	YAML
	while read -r path kind port; do
		printf '          - {path: %s, pathType: %s, backend: {service: {name: %s, port: {number: %s}}}}\n' "$path" "$kind" "$APP" "$port"
	done <<<"$(app_paths)"
}

workload() {
	local line host inside protocol
	cat <<-YAML
		# $TITLE $var_version, written by its installer.
		apiVersion: v1
		kind: Namespace
		metadata: {name: $var_namespace}
		---
		apiVersion: v1
		kind: PersistentVolumeClaim
		metadata: {name: $APP-data, namespace: $var_namespace}
		spec:
		  accessModes: [ReadWriteOnce]
		  ${var_storage_class:+storageClassName: $var_storage_class
		  }resources: {requests: {storage: $var_storage_size}}
		---
		apiVersion: apps/v1
		kind: Deployment
		metadata: {name: $APP, namespace: $var_namespace}
		spec:
		  replicas: 1
		  strategy: {type: Recreate}
		  selector: {matchLabels: {app: $APP}}
		  template:
		    metadata: {labels: {app: $APP}}
		    spec:
		      automountServiceAccountToken: false
		      enableServiceLinks: false
		      securityContext: {runAsNonRoot: true, runAsUser: $RUN_AS, runAsGroup: $RUN_AS, fsGroup: $RUN_AS, seccompProfile: {type: RuntimeDefault}}
		      containers:
		        - name: $APP
		          image: $IMAGE:$var_version
		          securityContext: {allowPrivilegeEscalation: false, readOnlyRootFilesystem: true, capabilities: {drop: [ALL]}}
		          resources: {requests: {cpu: 50m, memory: $MEMORY_USUAL}, limits: {memory: $MEMORY_MOST}}
		          readinessProbe: {httpGet: {path: $READY_PATH, port: $WEB_PORT}, periodSeconds: 5}
		          livenessProbe: {httpGet: {path: $READY_PATH, port: $WEB_PORT}, initialDelaySeconds: 20, periodSeconds: 30}
		          volumeMounts: [{name: data, mountPath: $DATA_PATH}, {name: tmp, mountPath: /tmp}]
		          env:
	YAML
	while IFS= read -r line; do printf '            - {name: %s, value: "%s"}\n' "${line%%=*}" "${line#*=}"; done <<<"$(app_env)"
	printf '          ports:\n'
	while read -r host inside protocol _; do
		printf '            - {containerPort: %s, protocol: %s}\n' "$inside" "$(printf %s "$protocol" | tr '[:lower:]' '[:upper:]')"
	done <<<"$(app_ports)"
	printf '      volumes: [{name: data, persistentVolumeClaim: {claimName: %s-data}}, {name: tmp, emptyDir: {}}]\n' "$APP"
}

# The address that devices use. A load balancer needs a moment to get one.
balancer_address() {
	local name=$APP address=''
	[ -z "$var_public_url" ] || name=$APP-devices
	for _ in $(seq 15); do
		address=$(kube -n "$var_namespace" get service "$name" --ignore-not-found -o 'jsonpath={.status.loadBalancer.ingress[0].ip}')
		[ -z "$address" ] || break
		sleep 2
	done
	printf '%s' "${address:-ADDRESS}"
}

# With an HTTPS address, an ingress serves the web pages. Without one, the load balancer does.
manifests() {
	workload
	if [ -n "$var_public_url" ]; then
		service "$APP" ClusterIP web
		ingress
		if [[ $(app_ports) == *' device '* ]]; then service "$APP-devices" LoadBalancer device; fi
	else
		service "$APP" LoadBalancer web device
	fi
}

main() {
	[ -n "${var_output:-}" ] || command -v kubectl >/dev/null 2>&1 || command -v k3s >/dev/null 2>&1 || fail "kubectl was not found"
	ask var_version "Version" "$VERSION" is_version
	ask var_namespace "Namespace" "$APP" is_name
	var_storage_class=${var_storage_class:-} var_storage_size=${var_storage_size:-$STORAGE} var_address=${var_address:-}
	[[ -z $var_storage_class || $var_storage_class =~ ^[a-z0-9.-]+$ ]] || fail "var_storage_class is not a name"
	[[ $var_storage_size =~ ^[1-9][0-9]*[MGT]i$ ]] || fail "var_storage_size: use a size such as 2Gi"
	is_address_or_empty "$var_address" || fail "var_address is wrong"
	app_questions
	manifests >"$work/$APP.yaml"
	if [ -n "${var_output:-}" ]; then
		cp "$work/$APP.yaml" "$var_output"
		say "Wrote $var_output. Nothing was changed on a cluster"
		return
	fi
	use_k3s_config
	kube get namespaces >/dev/null || fail "the cluster does not answer; on a k3s server, run this as root"
	confirm "Install $TITLE $var_version in namespace $var_namespace of $(kube config current-context)?"
	kube apply -f "$work/$APP.yaml"
	say "Waiting until $TITLE is ready"
	kube -n "$var_namespace" rollout status "deployment/$APP" --timeout=300s ||
		{ kube -n "$var_namespace" get pods,events >&2 && fail "$TITLE is not ready yet; see above"; }
	say "Done. $TITLE runs in namespace $var_namespace"
	app_done "$(balancer_address)" "$(kube -n "$var_namespace" logs "deployment/$APP")"
	note "Log:     kubectl -n $var_namespace logs -f deployment/$APP"
	note "Update:  run this installer again with the same answers"
}
