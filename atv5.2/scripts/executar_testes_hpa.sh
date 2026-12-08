#!/bin/bash
# Executa todos os testes de HPA automaticamente
# Uso: ./executar_testes_hpa.sh
# Requer apenas curl (nenhuma dependência externa)

DURACAO=180
CONCORRENCIA=30
PAUSA_ESTABILIZAR=60
PAUSA_ESCALAR=300
DIR_RESULTADOS=~/atv5.2/resultados
DIR_HPA=~/atv5.2/hpa

mkdir -p "$DIR_RESULTADOS"

MINIKUBE_IP=$(minikube ip)

gerar_carga() {
  local URL=$1
  local DURACAO=$2
  local CONCORRENCIA=$3
  local SAIDA=$4
  local FIM=$((SECONDS + DURACAO))
  local TOTAL=0
  local ERROS=0

  echo "url: $URL" > "$SAIDA"
  echo "concorrencia: $CONCORRENCIA" >> "$SAIDA"
  echo "duracao: ${DURACAO}s" >> "$SAIDA"
  echo "inicio: $(date)" >> "$SAIDA"
  echo "" >> "$SAIDA"

  for i in $(seq 1 $CONCORRENCIA); do
    (
      while [ $SECONDS -lt $FIM ]; do
        INICIO_REQ=$(date +%s%N)
        HTTP_CODE=$(curl -s -o /dev/null -w "%{http_code}" --max-time 30 "$URL")
        FIM_REQ=$(date +%s%N)
        TEMPO_MS=$(( (FIM_REQ - INICIO_REQ) / 1000000 ))
        echo "$SECONDS ${HTTP_CODE} ${TEMPO_MS}ms"
      done
    ) >> "${SAIDA}.worker${i}" 2>/dev/null &
  done

  wait

  echo "" >> "$SAIDA"
  echo "=== RESUMO ===" >> "$SAIDA"
  echo "fim: $(date)" >> "$SAIDA"

  TOTAL=0
  ERROS=0
  SOMA_MS=0
  for f in "${SAIDA}".worker*; do
    while read -r T CODE MS; do
      TOTAL=$((TOTAL + 1))
      VAL=${MS%ms}
      SOMA_MS=$((SOMA_MS + VAL))
      if [ "$CODE" != "200" ]; then
        ERROS=$((ERROS + 1))
      fi
    done < "$f"
    cat "$f" >> "$SAIDA"
    rm "$f"
  done

  if [ $TOTAL -gt 0 ]; then
    MEDIA=$((SOMA_MS / TOTAL))
  else
    MEDIA=0
  fi

  echo "" >> "$SAIDA"
  echo "total_requisicoes: $TOTAL" >> "$SAIDA"
  echo "erros: $ERROS" >> "$SAIDA"
  echo "tempo_medio: ${MEDIA}ms" >> "$SAIDA"
  echo "req_por_segundo: $(echo "scale=2; $TOTAL / $DURACAO" | bc)" >> "$SAIDA"

  echo "  Requisições: $TOTAL | Erros: $ERROS | Tempo médio: ${MEDIA}ms | Req/s: $(echo "scale=2; $TOTAL / $DURACAO" | bc)"
}

rodar_teste() {
  local APP=$1
  local POLITICA=$2
  local ARQUIVO_HPA=$3
  local PORTA=$4
  local ENDPOINT=$5
  local SAIDA="${DIR_RESULTADOS}/hpa-${APP}-por-${POLITICA}"

  echo ""
  echo "============================================"
  echo "  APP: $APP | POLÍTICA: $POLITICA"
  echo "============================================"

  echo "[1/7] Resetando deployment para 1 réplica..."
  kubectl scale deployment/${APP}-app --replicas=1
  sleep 15

  echo "[2/7] Aplicando HPA..."
  kubectl apply -f "$ARQUIVO_HPA"

  echo "[3/7] Esperando ${PAUSA_ESTABILIZAR}s para estabilizar..."
  sleep $PAUSA_ESTABILIZAR

  echo "[4/7] Estado antes do teste:"
  kubectl get hpa
  kubectl top pods

  echo "[5/7] Iniciando coleta de métricas em background..."
  ~/atv5.2/scripts/coletar_metricas.sh $((DURACAO + PAUSA_ESCALAR)) "${SAIDA}-metricas.txt" &
  PID_METRICAS=$!

  local URL="http://${MINIKUBE_IP}:${PORTA}${ENDPOINT}"
  echo "[6/7] Rodando teste de carga (${DURACAO}s, ${CONCORRENCIA} workers)..."
  echo "  URL: $URL"
  gerar_carga "$URL" "$DURACAO" "$CONCORRENCIA" "${SAIDA}-carga.txt"

  echo "[6.5/7] Esperando ${PAUSA_ESCALAR}s para observar scale-down..."
  sleep $PAUSA_ESCALAR

  echo "[7/7] Estado final:"
  kubectl get hpa | tee -a "${SAIDA}-metricas.txt"
  kubectl top pods | tee -a "${SAIDA}-metricas.txt"
  kubectl get pods | tee -a "${SAIDA}-metricas.txt"

  wait $PID_METRICAS 2>/dev/null

  echo "Removendo HPA..."
  kubectl delete -f "$ARQUIVO_HPA"
  sleep 10

  echo "Resultados salvos em ${SAIDA}-carga.txt e ${SAIDA}-metricas.txt"
  echo ""
}

echo "========================================"
echo "  TESTES DE HPA - INÍCIO"
echo "  $(date)"
echo "========================================"

# Verificação rápida: curl funciona?
echo "Testando conectividade..."
TEST=$(curl -s -o /dev/null -w "%{http_code}" --max-time 5 "http://${MINIKUBE_IP}:30001/health")
if [ "$TEST" != "200" ]; then
  echo "ERRO: não conseguiu acessar a app CPU em http://${MINIKUBE_IP}:30001/health (HTTP $TEST)"
  echo "Verifique se os pods estão rodando e os services estão corretos."
  exit 1
fi
echo "OK — apps acessíveis."
echo ""

# CPU-bound (n=500000: cálculo pesado de primos)
rodar_teste "cpu" "cpu"    "$DIR_HPA/cpu-hpa-cpu.yaml"    30001 "/cpu?n=500000"
rodar_teste "cpu" "memory" "$DIR_HPA/cpu-hpa-memory.yaml"  30001 "/cpu?n=500000"

# Memory-bound (mb=128, hold_ms=2000: aloca 256MB por 2s por requisição)
rodar_teste "mem" "cpu"    "$DIR_HPA/mem-hpa-cpu.yaml"    30002 "/mem?mb=128&hold_ms=2000"
rodar_teste "mem" "memory" "$DIR_HPA/mem-hpa-memory.yaml"  30002 "/mem?mb=128&hold_ms=2000"

# IO-bound (kb=10240: 10MB de escrita/leitura com fsync)
rodar_teste "io" "cpu"    "$DIR_HPA/io-hpa-cpu.yaml"    30003 "/io?kb=10240"
rodar_teste "io" "memory" "$DIR_HPA/io-hpa-memory.yaml"  30003 "/io?kb=10240"

echo "========================================"
echo "  TESTES DE HPA - FIM"
echo "  $(date)"
echo "========================================"
echo ""
echo "Todos os resultados estão em $DIR_RESULTADOS/"
ls -la "$DIR_RESULTADOS/"
