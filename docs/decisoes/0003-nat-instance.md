# 0003: Instância NAT no lugar do NAT Gateway

- **Status:** aceita
- **Data:** 2026-11-30

## Contexto

Os nós ficam em sub-redes privadas, sem IP público, mas precisam sair para a internet
para baixar imagens e pacotes, falar com o Let's Encrypt e alcançar os endpoints do SSM.

## Decisão

Uma instância `t4g.nano` (Amazon Linux 2023, arm64) com `source_dest_check = false`,
encaminhamento de IP e masquerade via nftables, tudo configurado no `user_data`. Junto
vai um endpoint de gateway do S3, que é gratuito e tira da NAT o tráfego do bucket que o
Ansible usa.

## Alternativas consideradas

| Opção | Custo/mês | Observação |
|---|---|---|
| NAT Gateway | ~US$ 33 + US$ 0,045/GB | Gerenciado e em HA dentro da AZ |
| **NAT instance t4g.nano** | **~US$ 3** | Ponto único de falha |
| Nós em sub-rede pública | US$ 0 de NAT | Cada nó com IP público: superfície de ataque maior |
| VPC endpoints (SSM, ECR...) | ~US$ 7 por endpoint por AZ | Não resolve pull do GHCR, Docker Hub e quay.io |

## Consequências

- A NAT é ponto único de falha, mas só para o tráfego de saída. Se ela cair, os nós não
  baixam imagens novas e perdem o SSM. O tráfego de entrada (NLB → workers) e os pods que
  já estão rodando não são afetados.
- Em produção eu usaria um NAT Gateway por AZ.
- Um detalhe que só apareceu na prática: com 512 MB de RAM, o `dnf` do boot era morto por
  falta de memória. O `user_data` cria um swap temporário que existe só durante a
  instalação.
