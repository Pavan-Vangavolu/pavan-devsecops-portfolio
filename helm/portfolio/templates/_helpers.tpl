{{- define "portfolio.labels" -}}
app.kubernetes.io/part-of: portfolio
app.kubernetes.io/managed-by: {{ .Release.Service }}
{{- end }}
{{- define "portfolio.podSecurity" -}}
securityContext:
  runAsNonRoot: true
  runAsUser: 10001
  seccompProfile: {type: RuntimeDefault}
{{- end }}
{{- define "portfolio.containerSecurity" -}}
securityContext:
  allowPrivilegeEscalation: false
  readOnlyRootFilesystem: true
  capabilities: {drop: ["ALL"]}
{{- end }}
