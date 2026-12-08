# Bastion (entrée joueur, optionnel)

Machine propre sur `dmz_net` (172.32.0.10). Pas de flag, pas de solution.
Le joueur s'y connecte en SSH (`PORT_BASTION_SSH`, user/mdp dans `.env`)
et attaque `dns-server` depuis là.

Inclus uniquement si le déploiement le souhaite :
    docker compose --profile player-access up -d
