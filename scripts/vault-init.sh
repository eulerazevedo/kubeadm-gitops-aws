#!/usr/bin/env bash
# Inicializa e configura o Vault de forma idempotente.
#  - init com recovery keys (o unseal é automático pela chave KMS);
#  - recovery key e root token vão para o SSM Parameter Store (SecureString),
#    nunca para o Git nem para a saída do terminal;
#  - KV v2 em secret/, auth kubernetes, policy demo-read, role external-secrets
#    e o segredo de demonstração secret/demo/web (chave message).
source "$(dirname "$0")/lib.sh"
ensure_cluster_access

vault_exec() { kubectl -n vault exec vault-0 -- env VAULT_TOKEN="${VAULT_TOKEN:-}" vault "$@"; }

log "aguardando os pods do Vault (Running, não Ready: Ready só depois do init)"
for _ in $(seq 1 90); do
  [ "$(kubectl -n vault get pod vault-0 -o jsonpath='{.status.phase}' 2>/dev/null)" = "Running" ] && break
  sleep 10
done

initialized=$(vault_exec status -format=json 2>/dev/null | jq -r .initialized || echo false)
if [ "$initialized" != "true" ]; then
  log "vault operator init"
  init_json=$(vault_exec operator init -recovery-shares=1 -recovery-threshold=1 -format=json)
  aws ssm put-parameter --type SecureString --overwrite --name "$SSM_PREFIX/vault/root-token" \
    --value "$(jq -r .root_token <<<"$init_json")" >/dev/null
  aws ssm put-parameter --type SecureString --overwrite --name "$SSM_PREFIX/vault/recovery-key" \
    --value "$(jq -r '.recovery_keys_b64[0]' <<<"$init_json")" >/dev/null
  unset init_json
  log "recovery key e root token guardados no SSM ($SSM_PREFIX/vault/*)"
else
  log "Vault já inicializado"
fi

VAULT_TOKEN=$(aws ssm get-parameter --with-decryption --name "$SSM_PREFIX/vault/root-token" \
  --query Parameter.Value --output text)
export VAULT_TOKEN

log "aguardando o líder do Raft"
for _ in $(seq 1 30); do vault_exec status -format=json | jq -e '.sealed == false' >/dev/null && break; sleep 5; done

vault_exec secrets list -format=json | jq -e '."secret/"' >/dev/null \
  || vault_exec secrets enable -path=secret kv-v2

vault_exec auth list -format=json | jq -e '."kubernetes/"' >/dev/null \
  || vault_exec auth enable kubernetes
# Dentro do pod, o Vault fala com o API server pelo Service padrão.
vault_exec write auth/kubernetes/config kubernetes_host=https://kubernetes.default.svc:443 >/dev/null

kubectl -n vault exec -i vault-0 -- env VAULT_TOKEN="$VAULT_TOKEN" vault policy write demo-read - <<'HCL' >/dev/null
path "secret/data/demo/*" {
  capabilities = ["read"]
}
HCL

# audience=vault: o Vault só aceita tokens emitidos para ele. O ESO pede o token
# com essa audience (serviceAccountRef.audiences no ClusterSecretStore), então um
# token do mesmo ServiceAccount feito para outro destino não serve aqui.
vault_exec write auth/kubernetes/role/external-secrets \
  bound_service_account_names=external-secrets \
  bound_service_account_namespaces=external-secrets \
  audience=vault \
  policies=demo-read ttl=1h >/dev/null

if ! vault_exec kv get -mount=secret demo/web >/dev/null 2>&1; then
  vault_exec kv put -mount=secret demo/web \
    message="Olá! Este texto veio do Vault via External Secrets Operator." >/dev/null
fi

log "Vault pronto: $(vault_exec status -format=json | jq -r '"ha_enabled=\(.ha_enabled) sealed=\(.sealed) storage=\(.storage_type)"')"
kubectl -n vault get pods -o wide
