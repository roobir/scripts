# The manifests for k3s or another Kubernetes, from what the app file says about ports, paths and settings.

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

namespace() { printf 'apiVersion: v1\nkind: Namespace\nmetadata: {name: %s}\n' "$var_namespace"; }

# probes: how Kubernetes finds out whether the app works. One with a command of its own restarts itself.
probes() {
	if [ -n "${READY_COMMAND:-}" ]; then
		printf 'readinessProbe: {exec: {command: [%s]}, periodSeconds: 5, timeoutSeconds: 5}\n' "${READY_COMMAND// /, }"
		return
	fi
	printf 'readinessProbe: {httpGet: {path: %s, port: %s}, periodSeconds: 5}\n' "$READY_PATH" "$WEB_PORT"
	printf '          livenessProbe: {httpGet: {path: %s, port: %s}, initialDelaySeconds: 20, periodSeconds: 30}\n' "$READY_PATH" "$WEB_PORT"
}

workload() {
	local line host inside protocol mount='' volume=''
	if [ -n "${RUN_PATH:-}" ]; then
		mount=", {name: run, mountPath: $RUN_PATH}"
		volume=', {name: run, emptyDir: {medium: Memory}}'
	fi
	cat <<-YAML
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
		      terminationGracePeriodSeconds: ${STOP_SECONDS:-30}
		      securityContext: {runAsNonRoot: true, runAsUser: $RUN_AS, runAsGroup: $RUN_AS, fsGroup: $RUN_AS, seccompProfile: {type: RuntimeDefault}}
		      containers:
		        - name: $APP
		          image: $IMAGE:$var_version
		          securityContext: {allowPrivilegeEscalation: false, readOnlyRootFilesystem: true, capabilities: {drop: [ALL]}}
		          resources: {requests: {cpu: 50m, memory: $MEMORY_USUAL}, limits: {memory: $MEMORY_MOST}}
		          $(probes)
		          volumeMounts: [{name: data, mountPath: $DATA_PATH}, {name: tmp, mountPath: /tmp}$mount]
		          env:
	YAML
	while IFS= read -r line; do [ -z "$line" ] || printf '            - {name: %s, value: "%s"}\n' "${line%%=*}" "${line#*=}"; done <<<"$(app_env)"
	if has_secrets; then printf '          envFrom: [{secretRef: {name: %s-secrets}}]\n' "$APP"; fi
	printf '          ports:\n'
	while read -r host inside protocol _; do
		printf '            - {containerPort: %s, protocol: %s}\n' "$inside" "$(printf %s "$protocol" | tr '[:lower:]' '[:upper:]')"
	done <<<"$(app_ports)"
	printf '      volumes: [{name: data, persistentVolumeClaim: {claimName: %s-data}}, {name: tmp, emptyDir: {}}%s]\n' "$APP" "$volume"
}

has_devices() { [[ $(app_ports) == *' device '* ]]; }

# With an HTTPS address, an ingress serves the web pages. Without one, the load balancer does.
manifests() {
	printf '# %s %s, written by its installer.\n' "$TITLE" "$var_version"
	namespace
	workload
	if [ -n "$var_public_url" ]; then
		service "$APP" ClusterIP web
		ingress
		if has_devices; then service "$APP-devices" LoadBalancer device; fi
	else
		service "$APP" LoadBalancer web device
	fi
}
