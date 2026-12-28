# Ibex Linux: prompt padrão do bash com usuário/host/pasta.
# Instalado em /etc/bash/ibex-prompt.sh (o bash do Alpine lê
# /etc/bash/bashrc, que carrega /etc/bash/*.sh) e em
# /etc/bashrc (builds de bash com SYS_BASHRC=/etc/bashrc,
# ex.: o bash do Nix/Home Manager). Sem isso o prompt nascia
# "bash-5.3$" pelado no Kitty (foto do Wilson, 27-28/12/2026):
# o ~/.bashrc do skel não cobre conta já criada nem é
# preservado quando o Home Manager assume o arquivo.
# Só substitui o prompt padrão/fallback: PS1 próprio do
# usuário no ~/.bashrc (lido depois) continua vencendo.
case $- in *i*) ;; *) return 2>/dev/null || exit 0 ;; esac
case "${PS1:-}" in
"" | '\s-\v\$ ' | '\h:\w\$ ')
	PS1='\u@\h:\w\$ '
	;;
esac
