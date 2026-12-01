#!/usr/bin/env bash
# Testes de fumaça do serviço público.
#   ./scripts/smoke-test.sh https://kubeadm.eulerazevedo.eng.br
set -uo pipefail
URL="${1:-https://kubeadm.eulerazevedo.eng.br}"
HOST="${URL#https://}"
pass=0; fail=0
ok()  { printf '  \033[32m✓\033[0m %s\n' "$1"; pass=$((pass+1)); }
nok() { printf '  \033[31m✗\033[0m %s\n' "$1"; fail=$((fail+1)); }

echo "Testando $URL"

ip=$(dig +short "$HOST" | tail -1)
[ -n "$ip" ] && ok "DNS resolve ($ip)" || nok "DNS não resolve"

code=$(curl -s -o /dev/null -w '%{http_code}' --max-time 10 "http://$HOST/")
[[ "$code" =~ ^30[18]$ ]] && ok "HTTP redireciona para HTTPS ($code)" || nok "HTTP sem redirect ($code)"

if curl -sS --max-time 10 -o /dev/null "$URL/"; then ok "TLS válido (cadeia verificada pelo curl)"; else nok "TLS inválido"; fi

issuer=$(echo | openssl s_client -connect "$HOST:443" -servername "$HOST" 2>/dev/null \
  | openssl x509 -noout -issuer -enddate 2>/dev/null | tr '\n' ' ')
[ -n "$issuer" ] && ok "certificado: $issuer" || nok "não leu o certificado"

hsts=$(curl -sI --max-time 10 "$URL/" | grep -i '^strict-transport-security' | tr -d '\r')
[ -n "$hsts" ] && ok "HSTS: ${hsts#*: }" || nok "sem cabeçalho HSTS"

body=$(curl -s --max-time 10 "$URL/api/whoami")
if echo "$body" | jq -e . >/dev/null 2>&1; then ok "API /api/whoami responde JSON"; else nok "API /api/whoami falhou"; fi

pods=$(for _ in $(seq 1 12); do curl -s --max-time 5 "$URL/api/whoami" | jq -r '.app.pod' 2>/dev/null; done | sort -u | wc -l | tr -d ' ')
[ "${pods:-0}" -ge 2 ] && ok "balanceamento entre réplicas ($pods pods distintos em 12 requisições)" \
  || nok "respostas vieram de $pods pod(s)"

echo; echo "resultado: $pass ok, $fail falha(s)"
[ "$fail" -eq 0 ]
