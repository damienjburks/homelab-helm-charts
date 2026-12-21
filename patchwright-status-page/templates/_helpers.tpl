{{- define "patchwright-status-page.labels" -}}
app: {{ .Release.Name }}
app.kubernetes.io/name: patchwright-status-page
app.kubernetes.io/instance: {{ .Release.Name }}
app.kubernetes.io/version: {{ .Chart.AppVersion | quote }}
{{- end }}

{{- define "patchwright-status-page.image" -}}
{{- if .Values.image.digest -}}
{{ .Values.image.repository }}@{{ .Values.image.digest }}
{{- else -}}
{{ .Values.image.repository }}:{{ .Values.image.tag }}
{{- end -}}
{{- end }}

{{- define "patchwright-status-page.certSecret" -}}
{{ .Release.Name }}-aws-client
{{- end }}
