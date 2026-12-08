# Provisionamento Horizontal e Vertical no Kubernetes

**Grupo:** 20
**Alunos:** Eyshila Buriti e Júlia Leal
**Matrículas:**

---

## 1. Instalação e Configuração dos Serviços de Provisionamento

### 1.1 Metrics Server (pré-requisito para HPA)

O Metrics Server é necessário para que o HPA consiga ler as métricas de CPU e memória dos pods. No Minikube, basta ativar o addon:

```bash
minikube addons enable metrics-server
```

Verificação:

```bash
kubectl top pods
```

### 1.2 VPA (Vertical Pod Autoscaler)

*(Eyshila preencher)*

---

## 2. Configuração das Políticas de Provisionamento

### 2.1 Resource Requests e Limits

Para que o HPA e o VPA funcionem, os Deployments precisam ter `resources.requests` definidos. Configuramos os seguintes valores iniciais:

| App | CPU request | Memory request |
|-----|------------|---------------|
| CPU | 50m | 64Mi |
| MEM | 50m | 64Mi |
| IO  | 50m | 64Mi |

### 2.2 HPA — Horizontal Pod Autoscaler (Júlia)

O HPA escala horizontalmente (aumenta ou diminui o número de réplicas/pods) com base em métricas de uso de recursos. Configuramos duas políticas diferentes para cada aplicação:

**Política 1 — Escalonamento por uso de CPU (averageUtilization: 50%)**

Quando o uso médio de CPU dos pods ultrapassa 50%, o HPA cria novas réplicas (até 5). Quando o uso cai, ele remove réplicas (mínimo 1).

Aplicações: `cpu-hpa-cpu.yaml`, `mem-hpa-cpu.yaml`, `io-hpa-cpu.yaml`

Justificativa: o limiar de 50% permite que o HPA reaja antes que os pods fiquem saturados, mantendo margem para absorver picos de demanda.

**Política 2 — Escalonamento por uso de memória (averageUtilization: 70%)**

Quando o uso médio de memória ultrapassa 70%, o HPA escala. O limiar é mais alto que o de CPU porque o consumo de memória tende a ser mais estável.

Aplicações: `cpu-hpa-memory.yaml`, `mem-hpa-memory.yaml`, `io-hpa-memory.yaml`

Justificativa: como a memória não flutua tanto quanto a CPU, um limiar mais alto evita escalonamentos desnecessários enquanto ainda protege contra esgotamento de memória.

**Parâmetros comuns:**
- `minReplicas: 1`
- `maxReplicas: 5`

### 2.3 VPA — Vertical Pod Autoscaler (Eyshila)

*(Eyshila preencher — descrever as duas políticas VPA por app: Auto e Off)*

---

## 3. Testes de Carga e Análise de Resultados

### 3.1 Metodologia

A geração de carga foi feita com múltiplos workers `curl` em paralelo (bash puro, sem dependências externas). Os testes foram automatizados pelo script `executar_testes_hpa.sh`, que executa todos os cenários sequencialmente.

**Parâmetros dos testes:**
- **Concorrência:** 30 workers simultâneos (processos curl em paralelo)
- **Coleta de métricas:** a cada 10 segundos (CPU, memória, número de réplicas, estado do HPA)

**Fases de cada teste:**
1. **Estabilização (60s):** após aplicar a política HPA, aguardamos 60 segundos para que o Metrics Server colete dados e o HPA reconheça o estado inicial
2. **Carga (180s):** enviamos requisições contínuas por 3 minutos — tempo suficiente para o HPA detectar o aumento de uso e criar novas réplicas (o HPA verifica métricas a cada 15s)
3. **Observação (300s):** paramos de enviar requisições e continuamos coletando métricas por 5 minutos, tempo suficiente para observar o scale-down completo (o Kubernetes aguarda 5 min de estabilização antes de remover réplicas)

**Cenários testados (6 no total):**
- 3 aplicações (CPU-bound, Memory-bound, IO-bound) × 2 políticas HPA (por CPU, por memória)

**Fluxo de cada teste:**
1. Aplicar a política HPA
2. Esperar 60s para estabilizar
3. Registrar estado inicial (réplicas, uso de recursos)
4. Iniciar coleta de métricas em background
5. Rodar carga com 30 workers curl por 180s
6. Esperar 300s para observar scale-down
7. Registrar estado final
8. Remover a política HPA
9. Aguardar 10s antes do próximo teste

**Endpoints utilizados:**
- CPU-bound: `/cpu?n=500000` (porta 30001) — cálculo pesado de primos
- Memory-bound: `/mem?mb=128&hold_ms=2000` (porta 30002) — aloca 256MB por 2s por requisição
- IO-bound: `/io?kb=10240` (porta 30003) — 10MB de escrita/leitura com fsync

### 3.2 Resultados HPA (Júlia)

#### Visão geral

![Gráfico comparativo de todos os cenários HPA](resultados/graficos/hpa-comparativo.png)

| App | Política | Escalou? | Réplicas (máx) | Scale-down | Req total | Erros | Tempo médio |
|-----|----------|----------|----------------|------------|-----------|-------|-------------|
| CPU | CPU 50% | Sim | 5 | Sim (→1) | 231 | 130 (56%) | 25098ms |
| CPU | Mem 70% | **Não** | 1 | N/A | 225 | 0 | 25579ms |
| MEM | CPU 50% | Sim | 5 | Sim (→1) | 1112 | 740 (67%) | 5018ms |
| MEM | Mem 70% | Sim | 5 | Parcial (→2) | 934 | 571 (61%) | 5995ms |
| IO | CPU 50% | Sim | 5 | Sim (→1) | 642 | 0 | 8463ms |
| IO | Mem 70% | Sim | 5 | **Não** (→5) | 666 | 0 | 8345ms |

#### App CPU-bound

**Teste 1 — HPA por CPU (50%)**

![CPU-bound — HPA por CPU](resultados/graficos/hpa-cpu-por-cpu.png)

| Métrica | Valor |
|---------|-------|
| Pico de uso de CPU | 1536% (768m por pod) |
| Réplicas (mín → máx → final) | 1 → 5 → 1 |
| Tempo para escalar | ~60s após início da carga |
| Tempo para scale-down | ~5 min após fim da carga |
| Total de requisições | 231 |
| Erros | 130 (56%) — timeouts pelo processamento pesado |
| Tempo médio de resposta | 25098ms |
| Req/s | 1.28 |

Progressão do uso de CPU: idle 4% → 1330% (2min) → 1492% (3min) → 1536% (4min) → 1076% (5min, fim da carga) → 4% (6min).

O HPA escalou gradualmente (1→3→4→5 réplicas em ~1 minuto) após detectar CPU acima do limiar. A taxa de erros alta é esperada: cada requisição calcula 500.000 primos, levando ~25s por req — os timeouts de 30s foram atingidos em vários casos. Após o fim da carga, o scale-down levou ~5 min (período padrão de estabilização do K8s).

**Teste 2 — HPA por memória (70%)**

![CPU-bound — HPA por Memória](resultados/graficos/hpa-cpu-por-memory.png)

| Métrica | Valor |
|---------|-------|
| Pico de uso de memória | 62% (40Mi de 64Mi request) |
| Réplicas | 1 (não escalou) |
| Pico de CPU (sem HPA por CPU) | 3770m |
| Total de requisições | 225 |
| Erros | 0 |
| Tempo médio de resposta | 25579ms |
| Req/s | 1.25 |

O HPA **não escalou** — a aplicação CPU-bound não consome memória significativa (pico 62%, abaixo do limiar de 70%). O uso de memória ficou estável entre 60-62% durante toda a carga. Isso demonstra que a política de escalonamento por memória é ineficaz para aplicações CPU-bound.

#### App Memory-bound

**Teste 1 — HPA por CPU (50%)**

![Memory-bound — HPA por CPU](resultados/graficos/hpa-mem-por-cpu.png)

| Métrica | Valor |
|---------|-------|
| Pico de uso de CPU | 672% (336m por pod) |
| Réplicas (mín → máx → final) | 1 → 5 → 1 |
| Tempo para escalar | ~30s após detecção (1→4→5) |
| Tempo para scale-down | ~5 min após fim da carga |
| Total de requisições | 1112 |
| Erros | 740 (67%) — pods com OOMKill/restarts |
| Tempo médio de resposta | 5018ms |
| Req/s | 6.17 |

Progressão: idle 4% → 672% (1.5min) → `<unknown>` (2.5-4.5min, pods reiniciando) → 288% (5min) → 18% → 4%.

O HPA escalou para 5 réplicas sob carga de CPU. Porém, como cada requisição aloca 128MB de memória sem resource limit, os pods sofreram **OOMKill** e entraram em ciclos de restart — daí o período `<unknown>` nas métricas (Metrics Server não consegue ler pods reiniciando). A taxa de erros alta (67%) reflete os pods crashando e reiniciando.

**Teste 2 — HPA por memória (70%)**

![Memory-bound — HPA por Memória](resultados/graficos/hpa-mem-por-memory.png)

| Métrica | Valor |
|---------|-------|
| Pico de uso de memória | 3324% (2.1Gi, ~33x o request de 64Mi) |
| Réplicas (mín → máx → final) | 1 → 5 → 2 |
| Tempo para escalar | ~60s (1→4 em 2min, →5 em 2.5min) |
| Total de requisições | 934 |
| Erros | 571 (61%) — OOMKill/restarts |
| Tempo médio de resposta | 5995ms |
| Req/s | 5.18 |

Progressão da memória: 23% → 3324% (2min) → 2541% (3min) → 1652% (4min) → 29% (5min, carga acabou) → 26%.

O HPA escalou rapidamente ao detectar memória a 3324%. Mesmo com 5 réplicas, os pods continuaram sofrendo OOMKill pois cada um recebia muitas requisições simultâneas alocando 128MB. O scale-down foi **parcial** (voltou para 2, não 1) — a memória residual dos pods manteve a utilização acima do limiar por mais tempo.

#### App IO-bound

**Teste 1 — HPA por CPU (50%)**

![IO-bound — HPA por CPU](resultados/graficos/hpa-io-por-cpu.png)

| Métrica | Valor |
|---------|-------|
| Pico de uso de CPU | 226% (113m por pod no pico) |
| Réplicas (mín → máx → final) | 1 → 4 → 5 → 1 |
| Tempo para escalar | 1→4 em ~2min, 4→5 em ~4min |
| Tempo para scale-down | ~5 min (voltou a 1) |
| Total de requisições | 642 |
| Erros | 0 |
| Tempo médio de resposta | 8463ms |
| Req/s | 3.56 |

Progressão: idle 4% → 198% (2.5min) → 212% → 226% (4min) → 50% (5min, carga distribuída) → 4% (6min).

O IO-app gerou carga de CPU moderada (operações de IO com fsync consomem CPU no kernel). O escalonamento foi gradual (1→4→5) e o scale-down completo. Zero erros, mostrando que o IO-app lida bem com a distribuição de carga.

**Teste 2 — HPA por memória (70%)**

![IO-bound — HPA por Memória](resultados/graficos/hpa-io-por-memory.png)

| Métrica | Valor |
|---------|-------|
| Pico de uso de memória | 379% (243Mi, ~6x o request de 64Mi) |
| Réplicas (mín → máx → final) | 1 → 5 → 5 (não fez scale-down) |
| Tempo para escalar | Imediato (já estava a 212% na estabilização) |
| Total de requisições | 666 |
| Erros | 0 |
| Tempo médio de resposta | 8345ms |
| Req/s | 3.70 |

Progressão: 212% (1min, já alto) → 371% (2min) → 379% (4min) → 357% (5-9min, estável).

O IO-app mantém alta ocupação de memória (buffers de IO) mesmo em idle — o uso de memória **não caiu** após o fim da carga (ficou em 357%). Isso impediu o scale-down completamente. Esta é uma característica importante: aplicações IO-bound que mantêm buffers em memória tornam a política HPA por memória problemática, pois nunca fazem scale-down.

#### Conclusões HPA

1. **A política por CPU é a mais eficaz para scale-up e scale-down**: funcionou corretamente nas 3 apps, com scale-down completo em todos os casos.
2. **A política por memória é problemática**: não escalou para CPU-bound (memória não é o gargalo), e não fez scale-down para IO-bound (memória não é liberada após a carga).
3. **Sem resource limits, apps memory-bound sofrem OOMKill**: o HPA adiciona réplicas, mas cada uma continua alocando memória sem limites, gerando crashes em cascata.
4. **O limite de 5 réplicas prejudicou o escalonamento**: em vários cenários (CPU-bound por CPU com 1536%, Memory-bound por memória com 3324%), o uso de recursos permaneceu muito acima do limiar mesmo com 5 réplicas. O HPA não conseguiu reduzir a utilização para o nível desejado porque atingiu o `maxReplicas`. Com um limite maior, o HPA teria criado mais pods e distribuído melhor a carga, reduzindo erros e tempo de resposta.
5. **O HPA reage em ~30-60s** após a carga começar, e o scale-down padrão leva ~5 min de estabilização.

### 3.3 Resultados VPA (Eyshila)

*(Eyshila preencher)*

### 3.4 Análise Comparativa HPA vs VPA

*(Preencher juntas após os testes — comparar:)*
- *Como cada mecanismo reagiu ao aumento de carga*
- *Tempo de resposta sob carga com HPA vs VPA*
- *Uso de recursos (CPU/memória) com cada abordagem*
- *Vantagens e desvantagens de cada mecanismo para cada tipo de app*
