#!/bin/bash
# Instala o VPA 1.8.1 no cluster Minikube e ajusta os componentes para
# recomendarem e aplicarem mudanças mais rápido (experimentos curtos).
# Uso: ./instalar_vpa.sh
set -e

# 1. Metrics Server (já usado pelo HPA; o comando não faz nada se já estiver ativo)
minikube addons enable metrics-server

# 2. Baixa o VPA (versão compatível com Kubernetes 1.36-1.38) e instala
cd ~
if [ ! -d autoscaler ]; then
  git clone --depth 1 --branch vertical-pod-autoscaler-1.8.1 https://github.com/kubernetes/autoscaler.git
fi
cd ~/autoscaler/vertical-pod-autoscaler
./hack/vpa-up.sh

# 3. Recommender: recalcula a cada 10s e dá mais peso ao uso recente
#    (padrão: a cada 1min, com histórico de meia-vida de 24h)
kubectl -n kube-system patch deployment vpa-recommender --type=json -p='[
  {"op":"add","path":"/spec/template/spec/containers/0/args","value":[
    "--recommender-interval=10s",
    "--cpu-histogram-decay-half-life=2m",
    "--memory-histogram-decay-half-life=2m",
    "--memory-aggregation-interval=1m",
    "--memory-aggregation-interval-count=3",
    "--pod-recommendation-min-memory-mb=64"
  ]}]'

# 4. Updater: verifica a cada 10s, aceita deployments com 1 réplica e pode
#    recriar pods com mais de 2 min mesmo dentro dos limites recomendados
#    (padrão: a cada 1min, mínimo 2 réplicas, 12h)
kubectl -n kube-system patch deployment vpa-updater --type=json -p='[
  {"op":"add","path":"/spec/template/spec/containers/0/args","value":[
    "--updater-interval=10s",
    "--min-replicas=1",
    "--in-recommendation-bounds-eviction-lifetime-threshold=2m"
  ]}]'

kubectl -n kube-system rollout status deployment/vpa-recommender
kubectl -n kube-system rollout status deployment/vpa-updater
kubectl -n kube-system rollout status deployment/vpa-admission-controller
kubectl -n kube-system get pods | grep vpa
