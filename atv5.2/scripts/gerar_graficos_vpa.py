#!/usr/bin/env python3
"""Gera gráficos e tabela-resumo dos testes VPA a partir dos arquivos de métricas.
Uso: python3 gerar_graficos_vpa.py
"""

import os
import re

import matplotlib
matplotlib.use('Agg')
import matplotlib.pyplot as plt

DIR_RESULTADOS = os.path.join(os.path.dirname(os.path.abspath(__file__)), '..', 'resultados')
DIR_GRAFICOS = os.path.join(DIR_RESULTADOS, 'graficos')
os.makedirs(DIR_GRAFICOS, exist_ok=True)

APPS = [('cpu', 'CPU-bound'), ('mem', 'Memory-bound'), ('io', 'IO-bound')]
POLITICAS = [('off', 'VPA Off'), ('recreate', 'VPA Recreate')]
COR_USO, COR_REQ, COR_ALVO = '#e74c3c', '#3498db', '#2ecc71'


def cpu_m(q):
    """'250m' -> 250, '1' -> 1000, '1.5' -> 1500 (millicores)."""
    if not q or q == '<none>':
        return None
    if q.endswith('m'):
        return float(q[:-1])
    if q.endswith('n'):
        return float(q[:-1]) / 1e6
    return float(q) * 1000


def mem_mi(q):
    """Converte quantidades de memória do Kubernetes para MiB."""
    if not q or q == '<none>':
        return None
    unidades = {'Ki': 1 / 1024, 'Mi': 1, 'Gi': 1024, 'Ti': 1024 ** 2,
                'k': 1e3 / 2 ** 20, 'M': 1e6 / 2 ** 20, 'G': 1e9 / 2 ** 20}
    for suf in ('Ki', 'Mi', 'Gi', 'Ti', 'k', 'M', 'G'):
        if q.endswith(suf):
            return float(q[:-len(suf)]) * unidades[suf]
    return float(q) / 2 ** 20


def parse_metricas(caminho, app):
    """Uma amostra a cada 10s: uso, request do pod e alvo do VPA (CPU e memória)."""
    amostras = []
    atual = None
    secao = None
    with open(caminho) as f:
        for linha in f:
            linha = linha.rstrip('\n')
            m = re.match(r'=== t=(\d+)s ===', linha)
            if m:
                atual = {'t': int(m.group(1)), 'cpu_uso': None, 'mem_uso': None,
                         'cpu_req': None, 'mem_req': None, 'cpu_alvo': None,
                         'mem_alvo': None, 'pods': set(), 'restarts': 0}
                amostras.append(atual)
                continue
            m = re.match(r'--- (\w+) ---', linha)
            if m:
                secao = m.group(1)
                continue
            if atual is None or not linha.strip():
                continue
            col = linha.split()
            if secao == 'Pods' and col[0].startswith(f'{app}-app-') and len(col) >= 3:
                atual['cpu_uso'] = (atual['cpu_uso'] or 0) + (cpu_m(col[1]) or 0)
                atual['mem_uso'] = (atual['mem_uso'] or 0) + (mem_mi(col[2]) or 0)
            elif secao == 'VPA' and col[0].startswith(f'{app}-app-vpa') and len(col) >= 4:
                atual['cpu_alvo'] = cpu_m(col[2])
                atual['mem_alvo'] = mem_mi(col[3])
            elif secao == 'Requests' and col[0].startswith(f'{app}-app-') and len(col) >= 5:
                if col[4] == 'Running':
                    atual['cpu_req'] = cpu_m(col[1])
                    atual['mem_req'] = mem_mi(col[2])
                    atual['pods'].add(col[0])
                    atual['restarts'] = max(atual['restarts'], int(col[3]) if col[3].isdigit() else 0)
    return [a for a in amostras if a['cpu_uso'] is not None or a['cpu_alvo'] is not None]


def ler_carga(caminho):
    res = {}
    if not os.path.exists(caminho):
        return res
    with open(caminho) as f:
        for linha in f:
            m = re.match(r'(total_requisicoes|erros|tempo_medio|req_por_segundo):\s*(\S+)', linha)
            if m:
                res[m.group(1)] = m.group(2)
    return res


def fases(ax):
    ax.axvspan(0, 1, alpha=0.05, color='gray', label='Estabilização')
    ax.axvspan(1, 4, alpha=0.1, color='orange', label='Carga (180s)')


def serie(amostras, chave):
    return [a['t'] / 60 for a in amostras], [a[chave] for a in amostras]


def plot_teste(app, nome_app, pol, nome_pol):
    arq = os.path.join(DIR_RESULTADOS, f'vpa-{app}-{pol}-metricas.txt')
    if not os.path.exists(arq):
        print(f'  SKIP {arq} (não encontrado)')
        return None
    amostras = parse_metricas(arq, app)
    if not amostras:
        print(f'  SKIP {arq} (sem dados)')
        return None

    fig, (ax_cpu, ax_mem) = plt.subplots(1, 2, figsize=(13, 5))
    for ax, rec, unid in ((ax_cpu, 'cpu', 'CPU (millicores)'), (ax_mem, 'mem', 'Memória (MiB)')):
        t, uso = serie(amostras, f'{rec}_uso')
        ax.plot(t, uso, color=COR_USO, linewidth=2, label='Uso real')
        t, req = serie(amostras, f'{rec}_req')
        ax.step(t, req, color=COR_REQ, linewidth=2, where='post', label='Request do pod')
        t, alvo = serie(amostras, f'{rec}_alvo')
        ax.plot(t, alvo, color=COR_ALVO, linewidth=2, linestyle='--', label='Recomendação VPA (target)')
        fases(ax)
        ax.set_xlabel('Tempo (min)')
        ax.set_ylabel(unid)
        ax.set_ylim(bottom=0)
        ax.set_title(unid.split(' ')[0])

    linhas, rotulos = ax_cpu.get_legend_handles_labels()
    fig.legend(linhas, rotulos, loc='lower center', ncol=5, fontsize=9, framealpha=0.95)
    fig.suptitle(f'{nome_app} — {nome_pol}', fontsize=13, fontweight='bold')
    fig.tight_layout(rect=[0, 0.08, 1, 0.95])
    caminho = os.path.join(DIR_GRAFICOS, f'vpa-{app}-{pol}.png')
    fig.savefig(caminho, dpi=150)
    plt.close(fig)
    print(f'  OK {caminho}')
    return amostras


def plot_comparativo(dados):
    fig, axes = plt.subplots(3, 2, figsize=(14, 12))
    for i, (app, nome_app) in enumerate(APPS):
        rec, unid = ('mem', 'Memória (MiB)') if app == 'mem' else ('cpu', 'CPU (m)')
        for j, (pol, nome_pol) in enumerate(POLITICAS):
            ax = axes[i][j]
            amostras = dados.get((app, pol))
            ax.set_title(f'{nome_app} — {nome_pol}', fontsize=10, fontweight='bold')
            if not amostras:
                ax.text(0.5, 0.5, 'Sem dados', ha='center', va='center')
                continue
            t, uso = serie(amostras, f'{rec}_uso')
            ax.plot(t, uso, color=COR_USO, linewidth=1.5)
            t, req = serie(amostras, f'{rec}_req')
            ax.step(t, req, color=COR_REQ, linewidth=1.5, where='post')
            t, alvo = serie(amostras, f'{rec}_alvo')
            ax.plot(t, alvo, color=COR_ALVO, linewidth=1.5, linestyle='--')
            ax.axvspan(1, 4, alpha=0.1, color='orange')
            ax.set_ylabel(unid)
            ax.set_ylim(bottom=0)
            if i == 2:
                ax.set_xlabel('Tempo (min)')
    from matplotlib.lines import Line2D
    leg = [Line2D([0], [0], color=COR_USO, lw=1.5, label='Uso real'),
           Line2D([0], [0], color=COR_REQ, lw=1.5, label='Request do pod'),
           Line2D([0], [0], color=COR_ALVO, lw=1.5, ls='--', label='Recomendação VPA'),
           Line2D([0], [0], color='orange', lw=6, alpha=0.3, label='Carga')]
    fig.legend(handles=leg, loc='lower center', ncol=4, fontsize=10, framealpha=0.95)
    fig.suptitle('Resultados VPA — Todos os Cenários', fontsize=14, fontweight='bold')
    fig.tight_layout(rect=[0, 0.04, 1, 0.97])
    caminho = os.path.join(DIR_GRAFICOS, 'vpa-comparativo.png')
    fig.savefig(caminho, dpi=150)
    plt.close(fig)
    print(f'  OK {caminho}')


def fmt(v, casas=0):
    return '-' if v is None else f'{v:.{casas}f}'


def tabela_resumo(dados):
    print('\n| App | Política | Pico CPU (m) | Pico mem (MiB) | Alvo VPA máx (CPU / mem) | Request final (CPU / mem) | Pods recriados | Req total | Erros | Tempo médio | Req/s |')
    print('|-----|----------|--------------|----------------|--------------------------|---------------------------|----------------|-----------|-------|-------------|-------|')
    for app, nome_app in APPS:
        for pol, nome_pol in POLITICAS:
            amostras = dados.get((app, pol))
            carga = ler_carga(os.path.join(DIR_RESULTADOS, f'vpa-{app}-{pol}-carga.txt'))
            if not amostras:
                continue
            def mx(ch):
                vals = [a[ch] for a in amostras if a[ch] is not None]
                return max(vals) if vals else None
            final = [a for a in amostras if a['cpu_req'] is not None]
            pods = set().union(*(a['pods'] for a in amostras))
            total = int(carga.get('total_requisicoes', 0) or 0)
            erros = int(carga.get('erros', 0) or 0)
            pct = f' ({100 * erros / total:.0f}%)' if total else ''
            print(f"| {nome_app} | {nome_pol} | {fmt(mx('cpu_uso'))} | {fmt(mx('mem_uso'))} | "
                  f"{fmt(mx('cpu_alvo'))}m / {fmt(mx('mem_alvo'))}Mi | "
                  f"{fmt(final[-1]['cpu_req'] if final else None)}m / {fmt(final[-1]['mem_req'] if final else None)}Mi | "
                  f"{max(len(pods) - 1, 0)} | {total} | {erros}{pct} | {carga.get('tempo_medio', '-')} | {carga.get('req_por_segundo', '-')} |")


if __name__ == '__main__':
    print('Gerando gráficos individuais...')
    dados = {}
    for app, nome_app in APPS:
        for pol, nome_pol in POLITICAS:
            a = plot_teste(app, nome_app, pol, nome_pol)
            if a:
                dados[(app, pol)] = a
    print('Gerando gráfico comparativo...')
    plot_comparativo(dados)
    tabela_resumo(dados)
    print('\nPronto!')
