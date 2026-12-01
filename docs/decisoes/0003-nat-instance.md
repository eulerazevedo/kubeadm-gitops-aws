# 0003: Instância NAT no lugar do NAT Gateway

- **Status:** aceita
- **Data:** 2026-11-30

## Contexto

Os nós ficam em sub-redes privadas, sem IP público, mas precisam sair para a internet:
pull de imagens, pacotes, Let's Encrypt e os endpoints do SSM.

## Decisão

Uma instância `t4g.nano` (Amazon Linux 2023, arm64) com `source_dest_check = false`,
encaminhamento de IP e masquerade via nftables, configurados no `user_data`. Mais um
endpoint de gateway do S3, que é gratuito e tira da NAT o tráfego do bucket do Ansible.

## Alternativas consideradas

| Opção | Custo/mês | Observação |
|---|---|---|
| NAT Gateway | ~US$ 33 + US$ 0,045/GB | Gerenciado e em HA dentro da AZ |
| **NAT instance t4g.nano** | **~US$ 3** | Ponto único de falha |
| Nós em sub-rede pública | US$ 0 de NAT | Cada nó com IP público: superfície de ataque maior |
| VPC endpoints (SSM, ECR...) | ~US$ 7 por endpoint por AZ | Não resolve pull do GHCR, Docker Hub e quay.io |

## Consequências

- **Ponto único de falha para o tráfego de SAÍDA.** Se a NAT cair, os nós não baixam
  imagens novas e perdem o SSM. O tráfego de ENTRADA (NLB → workers) e os pods já em
  execução não são afetados.
- Em produção: um NAT Gateway por AZ.
- Aprendizado registrado: com 512 MB de RAM, o `dnf` do boot era morto por falta de
  memória. O `user_data` cria um swap temporário só durante a instalação.
