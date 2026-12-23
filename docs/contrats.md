# Contrats entre ressources

Ce document est généré par `python scripts/contrats.py --doc` : il ne se modifie pas à la main.

## gf_admin

- Exports fournis
  - GetPublicProfile
  - LogAction
- Exports consommés
  - gf_core:Bannir
  - gf_core:BannirHorsLigne
  - gf_core:Debannir
  - gf_core:DefinirRole
  - gf_core:Freeze
  - gf_core:GetMode
  - gf_core:GetTeam
  - gf_core:GetWeaponCatalog
  - gf_core:ListerBans
  - gf_core:Notify
  - gf_core:Peut
  - gf_core:PeutAvertir
  - gf_core:Roles
  - gf_core:SetMode
  - gf_core:Spawn
  - gf_db:Pret
  - gf_inventory:GiveVehicleToLocker
  - gf_inventory:GiveWeaponToLocker
  - gf_lobby:EnRecherche
  - gf_lobby:GetCfxProfile
  - gf_stats:OffrirTrefles
  - gf_thumbs:Get
  - gf_ui:PopLayer
  - gf_ui:PushLayer
  - gf_vehicles:GetVehicles
- Événements émis
  - gf:healGranted
  - gf:spectating
  - gf:teleported
  - gf_ui:announce
  - gf_ui:notify
- Événements écoutés
  - gf:modeLeft
  - gf_core:modeChanged
  - gf_core:spawned
  - gf_testbridge:fermer
- State bags écrits
  - Aucun.
- State bags lus
  - Aucun.
- Dépendances dures
  - gf_core
  - gf_lobby
  - gf_ui
  - oxmysql
- Dépendances optionnelles
  - gf_db
  - gf_inventory
  - gf_stats
  - gf_thumbs
  - gf_vehicles
- Dette
  - cycle:gf_core
  - cycle:gf_inventory
  - cycle:gf_lobby
  - cycle:gf_stats
  - cycle:gf_thumbs
  - cycle:gf_vehicles

## gf_attack

- Exports fournis
  - CanJoin
  - GetMapChoices
  - PrepareMatch
  - RegisterSquads
  - SetNextMap
  - StartTestRound
- Exports consommés
  - gf_admin:LogAction
  - gf_core:BuildWeaponList
  - gf_core:DeleteVehicle
  - gf_core:Freeze
  - gf_core:GetMode
  - gf_core:GetOwnedWeapons
  - gf_core:GetSelectionSettings
  - gf_core:GetTeam
  - gf_core:GiveWeapons
  - gf_core:Notify
  - gf_core:Peut
  - gf_core:RegisterMode
  - gf_core:ResolveSelection
  - gf_core:SetMode
  - gf_core:SetProtected
  - gf_core:SetTeam
  - gf_core:Spawn
  - gf_lobby:ForceLaunchQueue
  - gf_lobby:GetCfxProfile
  - gf_maps:GetActiveMaps
- Événements émis
  - gf:itemUsed
  - gf:matchAborted
  - gf:matchEnded
  - gf:matchResults
  - gf:matchStarted
  - gf:modeKill
  - gf:phase
  - gf:roundEnded
  - gf:spectating
  - gf_ui:announce
  - gf_ui:hud
  - gf_ui:items
  - gf_ui:loadout_close
  - gf_ui:loadout_open
  - gf_ui:match_results
  - gf_ui:radio
  - gf_ui:scoreboard
- Événements écoutés
  - gf:loadoutChosen
  - gf:modeJoined
  - gf:modeLeft
  - gf:playerKilled
  - gf_core:modeChanged
  - gf_core:spawned
  - gf_maps:updated
- State bags écrits
  - gf_alive
- State bags lus
  - gf_alive
  - gf_mode
  - gf_protected
  - gf_team
- Dépendances dures
  - gf_core
  - gf_maps
  - gf_ui
- Dépendances optionnelles
  - gf_admin
  - gf_lobby
- Dette
  - cycle:gf_lobby

## gf_audit

- Exports fournis
  - Aucun.
- Exports consommés
  - gf_core:GetPlayersInMode
- Événements émis
  - gf:anomalie
- Événements écoutés
  - gf:armourGranted
  - gf:healGranted
  - gf:hit
  - gf:itemUsed
  - gf:modeJoined
  - gf:modeLeft
  - gf:playerKilled
  - gf:spawned
  - gf:spectating
  - gf:teleported
- State bags écrits
  - Aucun.
- State bags lus
  - Aucun.
- Dépendances dures
  - gf_core
- Dépendances optionnelles
  - Aucun.
- Dette
  - Aucun.

## gf_core

- Exports fournis
  - Bannir
  - BannirHorsLigne
  - BuildWeaponList
  - CheckModePlaces
  - CountPlayersInMode
  - Debannir
  - DefinirRole
  - DeleteModeVehicle
  - DeleteVehicle
  - Freeze
  - GetEquippedWeapons
  - GetMode
  - GetModeVehicle
  - GetOwnedWeapons
  - GetPlayersInMode
  - GetSelectionSettings
  - GetStarterWeapons
  - GetTeam
  - GetWeaponCatalog
  - GetWeaponThumbList
  - GiveModeVehicle
  - GiveWeapons
  - IsProtected
  - ListerBans
  - Notify
  - OwnsWeapon
  - Peut
  - PeutAvertir
  - RegisterMode
  - ResolveSelection
  - Role
  - Roles
  - SetMode
  - SetProtected
  - SetTeam
  - Spawn
  - UpdateWeapons
- Exports consommés
  - gf_admin:LogAction
  - gf_db:Pret
  - gf_vehicles:ApplyCustom
- Événements émis
  - gf:anomalie
  - gf:armourGranted
  - gf:hit
  - gf:modeJoined
  - gf:modeLeft
  - gf:playerKilled
  - gf:spawned
  - gf_audit:obstacle
  - gf_ui:hit
  - gf_ui:hud
  - gf_ui:kill
  - gf_ui:killfeed
  - gf_ui:notify
  - gf_ui:scoreboard
  - gf_ui:weapons
- Événements écoutés
  - Aucun.
- State bags écrits
  - gf_mode
  - gf_protected
  - gf_team
- State bags lus
  - gf_mode
  - gf_vehicle
  - gf_vehicle_base
  - gf_vehicle_custom
  - gf_vehicle_versions
- Dépendances dures
  - gf_ui
  - oxmysql
- Dépendances optionnelles
  - gf_admin
  - gf_db
  - gf_inventory
  - gf_vehicles
- Dette
  - cycle:gf_admin
  - cycle:gf_vehicles

## gf_db

- Exports fournis
  - Pret
  - Version
- Exports consommés
  - Aucun.
- Événements émis
  - Aucun.
- Événements écoutés
  - Aucun.
- State bags écrits
  - gf_db_version
- State bags lus
  - Aucun.
- Dépendances dures
  - oxmysql
- Dépendances optionnelles
  - Aucun.
- Dette
  - Aucun.

## gf_discord

- Exports fournis
  - ProfilMembre
- Exports consommés
  - Aucun.
- Événements émis
  - Aucun.
- Événements écoutés
  - Aucun.
- State bags écrits
  - Aucun.
- State bags lus
  - Aucun.
- Dépendances dures
  - Aucun.
- Dépendances optionnelles
  - Aucun.
- Dette
  - Aucun.

## gf_domination

- Exports fournis
  - AllowDamage
  - PrepareMatch
- Exports consommés
  - gf_core:BuildWeaponList
  - gf_core:GetMode
  - gf_core:Peut
  - gf_core:RegisterMode
  - gf_core:ResolveSelection
  - gf_core:SetMode
  - gf_core:SetTeam
  - gf_core:Spawn
  - gf_core:UpdateWeapons
- Événements émis
  - gf:matchEnded
  - gf:modeKill
- Événements écoutés
  - gf:modeJoined
  - gf:modeLeft
  - gf:playerKilled
  - gf_core:modeChanged
  - gf_inventory:selectionChanged
- State bags écrits
  - Aucun.
- State bags lus
  - Aucun.
- Dépendances dures
  - gf_core
  - gf_nuketown
- Dépendances optionnelles
  - Aucun.
- Dette
  - Aucun.

## gf_inventory

- Exports fournis
  - GetEquipped
  - GetObtained
  - GetOwnedVehicles
  - GetWeaponAccessories
  - GiveVehicleToLocker
  - GiveWeaponToLocker
- Exports consommés
  - gf_admin:LogAction
  - gf_core:GetMode
  - gf_core:GetOwnedWeapons
  - gf_core:GetWeaponCatalog
  - gf_core:Notify
  - gf_core:OwnsWeapon
  - gf_core:Peut
  - gf_core:ResolveSelection
  - gf_db:Pret
  - gf_lobby:RestoreLobbyWorld
  - gf_redzone:CanChangeWeapons
  - gf_vehicles:GetVehicles
  - gf_vehicles:SanitizeCustom
  - gf_weapons:GetWeaponMeta
- Événements émis
  - gf_vehicles:openMenu
- Événements écoutés
  - gf:modeJoined
  - gf:modeLeft
- State bags écrits
  - gf_vehicle
  - gf_vehicle_custom
- State bags lus
  - gf_vehicle_base
- Dépendances dures
  - gf_core
  - gf_db
  - gf_weapons
  - oxmysql
- Dépendances optionnelles
  - gf_admin
  - gf_db
  - gf_lobby
  - gf_redzone
  - gf_vehicles
- Dette
  - cycle:gf_admin

## gf_journal

- Exports fournis
  - Aucun.
- Exports consommés
  - gf_core:GetMode
  - gf_core:GetTeam
  - gf_db:Pret
- Événements émis
  - Aucun.
- Événements écoutés
  - gf:anomalie
  - gf:hit
  - gf:matchAborted
  - gf:matchEnded
  - gf:matchResults
  - gf:matchStarted
  - gf:modeJoined
  - gf:modeKill
  - gf:modeLeft
  - gf:phase
  - gf:playerKilled
  - gf:roundEnded
- State bags écrits
  - Aucun.
- State bags lus
  - Aucun.
- Dépendances dures
  - gf_db
  - oxmysql
- Dépendances optionnelles
  - Aucun.
- Dette
  - dependance-cachee:gf_core

## gf_killcam

- Exports fournis
  - RemainingMs
- Exports consommés
  - gf_core:Peut
  - gf_ui:GetHudState
  - gf_ui:GetPrefs
  - gf_ui:PopLayer
  - gf_ui:PushLayer
- Événements émis
  - Aucun.
- Événements écoutés
  - gf:playerKilled
  - gf_core:spawned
  - gf_ui:beforeLoadout
  - gf_ui:hudMessage
  - gf_ui:prefsChanged
- State bags écrits
  - Aucun.
- State bags lus
  - gf_mode
- Dépendances dures
  - gf_core
  - gf_ui
- Dépendances optionnelles
  - Aucun.
- Dette
  - Aucun.

## gf_loadscreen

- Exports fournis
  - Aucun.
- Exports consommés
  - Aucun.
- Événements émis
  - Aucun.
- Événements écoutés
  - Aucun.
- State bags écrits
  - Aucun.
- State bags lus
  - Aucun.
- Dépendances dures
  - Aucun.
- Dépendances optionnelles
  - Aucun.
- Dette
  - Aucun.

## gf_lobby

- Exports fournis
  - EnRecherche
  - ForceLaunchQueue
  - GetCfxProfile
  - GetLobbyAppearance
  - RestoreLobbyWorld
- Exports consommés
  - gf_admin:LogAction
  - gf_attack:CanJoin
  - gf_attack:GetMapChoices
  - gf_attack:PrepareMatch
  - gf_attack:RegisterSquads
  - gf_attack:SetNextMap
  - gf_core:CheckModePlaces
  - gf_core:CountPlayersInMode
  - gf_core:GetMode
  - gf_core:Peut
  - gf_core:SetMode
  - gf_db:Pret
  - gf_discord:ProfilMembre
  - gf_domination:PrepareMatch
  - gf_stats:GetPlayerStats
  - gf_thumbs:Get
  - gf_ui:GetLayers
  - gf_ui:GetPrefs
  - gf_ui:SetPref
- Événements émis
  - gf_admin:open
  - gf_inventory:customVehicle
  - gf_inventory:equip
  - gf_inventory:equipVehicle
  - gf_inventory:requestLocker
  - gf_menu:openAccessories
  - gf_menu:openCrosshair
  - gf_pass:buyPremium
  - gf_pass:claim
  - gf_pass:pass
  - gf_stats:addFriend
  - gf_stats:boutique
  - gf_stats:buyPack
  - gf_stats:crates
  - gf_stats:economy
  - gf_stats:friends
  - gf_stats:leaderboard
  - gf_stats:openCrate
  - gf_stats:removeFriend
  - gf_stats:search
  - gf_ui:hud
  - gf_ui:notify
- Événements écoutés
  - gf:modeJoined
  - gf:modeLeft
  - gf_core:modeChanged
  - gf_core:spawned
  - gf_inventory:locker
  - gf_menu:carteNative
  - gf_pass:hub
  - gf_stats:hub
  - gf_ui:layersChanged
- State bags écrits
  - Aucun.
- State bags lus
  - gf_mode
- Dépendances dures
  - gf_core
  - oxmysql
- Dépendances optionnelles
  - gf_admin
  - gf_attack
  - gf_db
  - gf_discord
  - gf_domination
  - gf_menu
  - gf_stats
  - gf_thumbs
  - gf_ui
- Dette
  - cycle:gf_admin
  - cycle:gf_attack

## gf_maps

- Exports fournis
  - GetActiveMaps
  - GetMaps
- Exports consommés
  - gf_admin:LogAction
  - gf_core:Notify
  - gf_core:Peut
  - gf_core:SetMode
  - gf_ui:PopLayer
  - gf_ui:PushLayer
- Événements émis
  - gf_menu:carteNative
- Événements écoutés
  - gf_testbridge:fermer
- State bags écrits
  - Aucun.
- State bags lus
  - gf_mode
- Dépendances dures
  - gf_core
  - gf_ui
- Dépendances optionnelles
  - gf_admin
- Dette
  - Aucun.

## gf_menu

- Exports fournis
  - Aucun.
- Exports consommés
  - gf_admin:GetPublicProfile
  - gf_core:GetMode
  - gf_core:Peut
  - gf_lobby:GetCfxProfile
  - gf_redzone:CasierAutorise
  - gf_screen:FermerVue
  - gf_stats:GetPlayerStats
  - gf_thumbs:Get
  - gf_ui:PopLayer
  - gf_ui:PushLayer
- Événements émis
  - gf_admin:open
  - gf_inventory:adminGive
  - gf_inventory:equip
  - gf_inventory:requestLocker
  - gf_inventory:setAccessories
- Événements écoutés
  - gf_core:modeChanged
  - gf_core:spawned
  - gf_inventory:accessoriesSaved
  - gf_inventory:adminData
  - gf_inventory:locker
  - gf_inventory:openAdmin
  - gf_lobby:state
  - gf_testbridge:fermer
- State bags écrits
  - Aucun.
- State bags lus
  - gf_mode
- Dépendances dures
  - gf_core
  - gf_ui
- Dépendances optionnelles
  - gf_admin
  - gf_lobby
  - gf_redzone
  - gf_screen
  - gf_stats
  - gf_thumbs
- Dette
  - Aucun.

## gf_nuketown

- Exports fournis
  - Aucun.
- Exports consommés
  - Aucun.
- Événements émis
  - Aucun.
- Événements écoutés
  - Aucun.
- State bags écrits
  - Aucun.
- State bags lus
  - Aucun.
- Dépendances dures
  - Aucun.
- Dépendances optionnelles
  - Aucun.
- Dette
  - Aucun.

## gf_pass

- Exports fournis
  - Aucun.
- Exports consommés
  - gf_db:Pret
  - gf_inventory:GiveVehicleToLocker
  - gf_inventory:GiveWeaponToLocker
  - gf_stats:DepenserTrefles
  - gf_stats:GagnerTrefles
  - gf_stats:IdentifierOf
- Événements émis
  - Aucun.
- Événements écoutés
  - gf:matchEnded
  - gf:modeKill
- State bags écrits
  - Aucun.
- State bags lus
  - Aucun.
- Dépendances dures
  - gf_db
  - gf_stats
  - oxmysql
- Dépendances optionnelles
  - Aucun.
- Dette
  - dependance-cachee:gf_inventory

## gf_redzone

- Exports fournis
  - AllowDamage
  - CanChangeWeapons
  - CasierAutorise
- Exports consommés
  - gf_admin:LogAction
  - gf_core:BuildWeaponList
  - gf_core:DeleteModeVehicle
  - gf_core:GetEquippedWeapons
  - gf_core:GetMode
  - gf_core:GetModeVehicle
  - gf_core:GetSelectionSettings
  - gf_core:GiveModeVehicle
  - gf_core:Notify
  - gf_core:Peut
  - gf_core:RegisterMode
  - gf_core:ResolveSelection
  - gf_core:SetMode
  - gf_core:SetProtected
  - gf_core:Spawn
  - gf_core:UpdateWeapons
  - gf_killcam:RemainingMs
  - gf_maps:GetActiveMaps
- Événements émis
  - gf:healGranted
  - gf:matchEnded
  - gf:matchResults
  - gf:matchStarted
  - gf:modeKill
  - gf:phase
  - gf_ui:announce
  - gf_ui:hud
  - gf_ui:scoreboard
  - gf_ui:scoreboard_show
- Événements écoutés
  - gf:modeJoined
  - gf:modeLeft
  - gf:playerKilled
  - gf_core:modeChanged
  - gf_core:spawned
  - gf_inventory:selectionChanged
  - gf_ui:scoreboardOpen
- State bags écrits
  - Aucun.
- State bags lus
  - Aucun.
- Dépendances dures
  - gf_core
  - gf_maps
  - gf_ui
- Dépendances optionnelles
  - gf_admin
  - gf_killcam
- Dette
  - Aucun.

## gf_screen

- Exports fournis
  - FermerVue
- Exports consommés
  - gf_admin:LogAction
  - gf_core:GetWeaponThumbList
  - gf_core:Notify
  - gf_core:Peut
  - gf_ui:PopLayer
  - gf_ui:PushLayer
- Événements émis
  - Aucun.
- Événements écoutés
  - Aucun.
- State bags écrits
  - Aucun.
- State bags lus
  - gf_mode
- Dépendances dures
  - gf_admin
  - gf_core
  - gf_ui
- Dépendances optionnelles
  - gf_admin
- Dette
  - Aucun.

## gf_stats

- Exports fournis
  - DepenserTrefles
  - GagnerTrefles
  - GetPlayerStats
  - IdentifierOf
  - OffrirCoins
  - OffrirTrefles
- Exports consommés
  - gf_admin:LogAction
  - gf_core:GetStarterWeapons
  - gf_core:GetWeaponCatalog
  - gf_core:Notify
  - gf_core:Peut
  - gf_db:Pret
  - gf_inventory:GetObtained
  - gf_inventory:GetOwnedVehicles
  - gf_inventory:GiveVehicleToLocker
  - gf_inventory:GiveWeaponToLocker
  - gf_vehicles:GetVehicles
- Événements émis
  - Aucun.
- Événements écoutés
  - gf:matchEnded
  - gf:modeKill
- State bags écrits
  - Aucun.
- State bags lus
  - Aucun.
- Dépendances dures
  - gf_db
  - oxmysql
- Dépendances optionnelles
  - gf_admin
  - gf_core
  - gf_vehicles
- Dette
  - cycle:gf_admin
  - dependance-cachee:gf_inventory

## gf_thumbs

- Exports fournis
  - Get
- Exports consommés
  - gf_admin:LogAction
  - gf_core:Notify
  - gf_core:Peut
  - gf_vehicles:ApplyCustom
- Événements émis
  - Aucun.
- Événements écoutés
  - gf_core:modeChanged
- State bags écrits
  - gf_thumbs_fichiers
- State bags lus
  - gf_mode
  - gf_thumbs_fichiers
- Dépendances dures
  - gf_core
- Dépendances optionnelles
  - gf_admin
  - gf_vehicles
- Dette
  - cycle:gf_admin
  - cycle:gf_vehicles

## gf_ui

- Exports fournis
  - GetHudState
  - GetLayers
  - GetPrefs
  - PopLayer
  - PushLayer
  - SetPref
- Exports consommés
  - gf_thumbs:Get
- Événements émis
  - gf:loadoutChosen
- Événements écoutés
  - gf_thumbs:updated
- State bags écrits
  - Aucun.
- State bags lus
  - gf_mode
- Dépendances dures
  - Aucun.
- Dépendances optionnelles
  - gf_thumbs
- Dette
  - Aucun.

## gf_vehicles

- Exports fournis
  - ApplyCustom
  - GetThumbList
  - GetVehicles
  - SanitizeCustom
- Exports consommés
  - gf_admin:LogAction
  - gf_core:Notify
  - gf_core:Peut
  - gf_thumbs:Get
  - gf_ui:PopLayer
  - gf_ui:PushLayer
- Événements émis
  - gf_inventory:customClosed
  - gf_inventory:saveVehicleCustom
- Événements écoutés
  - gf_testbridge:fermer
- State bags écrits
  - gf_vehicle_base
  - gf_vehicle_customs
  - gf_vehicle_pack
  - gf_vehicle_versions
- State bags lus
  - gf_vehicle_customs
  - gf_vehicle_pack
  - gf_vehicle_versions
- Dépendances dures
  - gf_ui
- Dépendances optionnelles
  - gf_admin
  - gf_thumbs
- Dette
  - cycle:gf_admin
  - cycle:gf_core
  - cycle:gf_thumbs
  - dependance-cachee:gf_core

## gf_weapons

- Exports fournis
  - GetWeaponMeta
- Exports consommés
  - Aucun.
- Événements émis
  - Aucun.
- Événements écoutés
  - Aucun.
- State bags écrits
  - Aucun.
- State bags lus
  - Aucun.
- Dépendances dures
  - Aucun.
- Dépendances optionnelles
  - Aucun.
- Dette
  - Aucun.

## Propriétaires des événements `gf:*`

| Événement | Émetteurs | Écouteurs |
| --- | --- | --- |
| gf:anomalie | gf_audit, gf_core | gf_journal |
| gf:armourGranted | gf_core | gf_audit |
| gf:healGranted | gf_admin, gf_redzone | gf_audit |
| gf:hit | gf_core | gf_audit, gf_journal |
| gf:itemUsed | gf_attack | gf_audit |
| gf:loadoutChosen | gf_ui | gf_attack |
| gf:matchAborted | gf_attack | gf_journal |
| gf:matchEnded | gf_attack, gf_domination, gf_redzone | gf_journal, gf_pass, gf_stats |
| gf:matchResults | gf_attack, gf_redzone | gf_journal |
| gf:matchStarted | gf_attack, gf_redzone | gf_journal |
| gf:modeJoined | gf_core | gf_attack, gf_audit, gf_domination, gf_inventory, gf_journal, gf_lobby, gf_redzone |
| gf:modeKill | gf_attack, gf_domination, gf_redzone | gf_journal, gf_pass, gf_stats |
| gf:modeLeft | gf_core | gf_admin, gf_attack, gf_audit, gf_domination, gf_inventory, gf_journal, gf_lobby, gf_redzone |
| gf:phase | gf_attack, gf_redzone | gf_journal |
| gf:playerKilled | gf_core | gf_attack, gf_audit, gf_domination, gf_journal, gf_killcam, gf_redzone |
| gf:roundEnded | gf_attack | gf_journal |
| gf:spawned | gf_core | gf_audit |
| gf:spectating | gf_admin, gf_attack | gf_audit |
| gf:teleported | gf_admin | gf_audit |
