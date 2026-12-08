#!/bin/bash
# Executa todos os testes de VPA automaticamente (mesmos parâmetros dos testes de HPA)
# Uso: ./executar_testes_vpa.sh
# Requer apenas curl (nenhuma dependência externa)

DURACAO=180
CONCORRENCIA=30
PAUSA_ESTABILIZAR=60
PAUSA_OBSERVAR=300
DIR_RESULTADOS=~/atv5.2/resultados
DIR_VPA=~/atv5.2/vpa

mkdir -p "$DIR_RESULTADOS"

MINIKUBE_IP=$(minikube ip)

gerar_carga() {
  local URL=$1
  local DURACAO=$2
  local CONCORRENCIA=$3
  local SAIDA=$4
  local FIM=$((SECONDS + DURACAO))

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

  local TOTAL=0
  local ERROS=0
  local SOMA_MS=0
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

  local MEDIA=0
  if [ $TOTAL -gt 0 ]; then
    MEDIA=$((SOMA_MS / TOTAL))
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
  local ARQUIVO_VPA=$3
  local PORTA=$4
  local ENDPOINT=$5
  local SAIDA="${DIR_RESULTADOS}/vpa-${APP}-${POLITICA}"

  echo ""
  echo "============================================"
  echo "  APP: $APP | POLÍTICA VPA: $POLITICA"
  echo "============================================"

  echo "[1/7] Resetando deployment (1 réplica, requests originais 50m/64Mi)..."
  kubectl delete hpa --all --ignore-not-found >/dev/null
  kubectl delete vpa --all --ignore-not-found >/dev/null
  kubectl scale deployment/${APP}-app --replicas=1
  kubectl rollout restart deployment/${APP}-app
  kubectl rollout status deployment/${APP}-app --timeout=180s
  sleep 15

  echo "[2/7] Aplicando VPA e iniciando coleta de métricas..."
  kubectl apply -f "$ARQUIVO_VPA"
  ~/atv5.2/scripts/coletar_metricas_vpa.sh $((PAUSA_ESTABILIZAR + DURACAO + PAUSA_OBSERVAR)) "${SAIDA}-metricas.txt" &
  PID_METRICAS=$!

  echo "[3/7] Esperando ${PAUSA_ESTABILIZAR}s para estabilizar..."
  sleep $PAUSA_ESTABILIZAR

  echo "[4/7] Estado antes da carga:"
  kubectl get vpa
  kubectl top pods

  local URL="http://${MINIKUBE_IP}:${PORTA}${ENDPOINT}"
  echo "[5/7] Rodando teste de carga (${DURACAO}s, ${CONCORRENCIA} workers)..."
  echo "  URL: $URL"
  gerar_carga "$URL" "$DURACAO" "$CONCORRENCIA" "${SAIDA}-carga.txt"

  echo "[6/7] Esperando ${PAUSA_OBSERVAR}s para observar o VPA depois da carga..."
  sleep $PAUSA_OBSERVAR
  wait $PID_METRICAS 2>/dev/null

  echo "[7/7] Estado final:"
  kubectl describe vpa | tee "${SAIDA}-vpa-final.txt"
  kubectl get pods | tee -a "${SAIDA}-vpa-final.txt"

  echo "Removendo VPA..."
  kubectl delete -f "$ARQUIVO_VPA"
  sleep 10

  echo "Resultados salvos em ${SAIDA}-carga.txt, ${SAIDA}-metricas.txt e ${SAIDA}-vpa-final.txt"
}

echo "========================================"
echo "  TESTES DE VPA - INÍCIO"
echo "  $(date)"
echo "========================================"

echo "Testando conectividade..."
TEST=$(curl -s -o /dev/null -w "%{http_code}" --max-time 5 "http://${MINIKUBE_IP}:30001/health")
if [ "$TEST" != "200" ]; then
  echo "ERRO: não conseguiu acessar a app CPU em http://${MINIKUBE_IP}:30001/health (HTTP $TEST)"
  exit 1
fi
echo "OK — apps acessíveis."

# Pode rodar só uma app: ./executar_testes_vpa.sh cpu
APPS=${1:-"cpu mem io"}

for APP in $APPS; do
  case $APP in
    cpu) PORTA=30001; ENDPOINT="/cpu?n=500000" ;;
    mem) PORTA=30002; ENDPOINT="/mem?mb=128&hold_ms=2000" ;;
    io)  PORTA=30003; ENDPOINT="/io?kb=10240" ;;
  esac
  rodar_teste "$APP" "off"      "$DIR_VPA/${APP}-vpa-off.yaml"      $PORTA "$ENDPOINT"
  rodar_teste "$APP" "recreate" "$DIR_VPA/${APP}-vpa-recreate.yaml" $PORTA "$ENDPOINT"
done

echo "========================================"
echo "  TESTES DE VPA - FIM"
echo "  $(date)"
echo "========================================"
ls -la "$DIR_RESULTADOS"/vpa-*
