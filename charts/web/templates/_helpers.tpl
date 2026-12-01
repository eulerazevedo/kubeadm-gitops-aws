{{/*
Labels comuns a todos os objetos do chart.
*/}}
{{- define "web.commonLabels" -}}
helm.sh/chart: {{ printf "%s-%s" .Chart.Name .Chart.Version | replace "+" "_" | trunc 63 | trimSuffix "-" }}
app.kubernetes.io/part-of: kubeadm-gitops-aws
app.kubernetes.io/managed-by: {{ .Release.Service }}
{{- end -}}

{{/*
Seletor de um componente. Uso: include "web.selectorLabels" (dict "name" "web" "ctx" $)
Os nomes dos objetos são fixos ("web" e "whoami") porque o app usa
http://whoami:80 e as NetworkPolicies selecionam por esses labels.
*/}}
{{- define "web.selectorLabels" -}}
app.kubernetes.io/name: {{ .name }}
app.kubernetes.io/instance: {{ .ctx.Release.Name }}
{{- end -}}

{{- define "web.labels" -}}
{{ include "web.commonLabels" .ctx }}
{{ include "web.selectorLabels" . }}
app.kubernetes.io/component: {{ .component }}
{{- with .version }}
app.kubernetes.io/version: {{ . | quote }}
{{- end }}
{{- end -}}

{{/*
securityContext de pod compatível com Pod Security Standards "restricted".
Uso: include "web.podSecurityContext" 65532
*/}}
{{- define "web.podSecurityContext" -}}
runAsNonRoot: true
runAsUser: {{ . }}
runAsGroup: {{ . }}
fsGroup: {{ . }}
seccompProfile:
  type: RuntimeDefault
{{- end -}}

{{- define "web.containerSecurityContext" -}}
allowPrivilegeEscalation: false
readOnlyRootFilesystem: true
privileged: false
capabilities:
  drop:
    - ALL
{{- end -}}

{{/*
topologySpreadConstraints. Uso: include "web.topologySpread" (dict "name" "web" "ctx" $)
matchLabelKeys com pod-template-hash faz o spread considerar só os pods da
mesma revisão, o que mantém a distribuição correta durante um rollout.
*/}}
{{- define "web.topologySpread" -}}
{{- $root := .ctx -}}
{{- $name := .name -}}
{{- if $root.Values.topologySpread.enabled }}
topologySpreadConstraints:
{{- range $root.Values.topologySpread.topologyKeys }}
  - maxSkew: {{ $root.Values.topologySpread.maxSkew }}
    topologyKey: {{ . }}
    whenUnsatisfiable: {{ $root.Values.topologySpread.whenUnsatisfiable }}
    labelSelector:
      matchLabels:
        {{- include "web.selectorLabels" (dict "name" $name "ctx" $root) | nindent 8 }}
    matchLabelKeys:
      - pod-template-hash
{{- end }}
{{- end }}
{{- end -}}
