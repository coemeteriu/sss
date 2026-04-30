#===============================================================================
# AnilLanRework - Patch v2
# Corrige:
#   1. Cliente nao via preview dos dois times (local_party_blob vazio no cliente)
#   2. Limite de selecao do cliente deve ser igual ao tamanho da party do host
#   3. Host: selected_party enviada no invite para o cliente usar no preview
#===============================================================================

module AnilLanRework
  module BattleSync
    class << self

      # ----------------------------------------------------------------------
      # selected_pvp_party — deserializa o blob negociado (host e cliente)
      # ----------------------------------------------------------------------
      def selected_pvp_party(ctx)
        return [] unless ctx && ctx.mode == :pvp

        unless Array(ctx.local_party_blob).empty?
          party = AnilLanRework::Serializer.deserialize_party(ctx.local_party_blob)
          return party unless party.empty?
        end

        unless Array(ctx.local_party_order).empty?
          party = party_from_order(ctx.local_party_order)
          return party unless party.empty?
        end

        if custom_duel_rules?(ctx.rules)
          party = party_from_order(normalize_duel_rules(ctx.rules)["local_party_order"])
          return party unless party.empty?
        end

        []
      rescue
        []
      end

      # ----------------------------------------------------------------------
      # request_duel — envia selected_party E size = tamanho da party escolhida
      # ----------------------------------------------------------------------
      alias anil_v2_original_request_duel request_duel unless method_defined?(:anil_v2_original_request_duel)
      def request_duel(peer, size: 1, party: nil, full_party: nil, rules: nil)
        duel_rules = normalize_duel_rules(rules)
        duel_rules["style"] = duel_style_from_rules(duel_rules, size)

        selected_party = Array(party)
        selected_party = $player.party if selected_party.empty?
        preview_party  = Array(full_party)
        preview_party  = $player.party if preview_party.empty?

        # size reflete o numero real de pokemons escolhidos
        effective_size = selected_party.length
        effective_size = size if effective_size <= 0

        battle_id = build_battle_id("duel")
        seed      = rand(0x3FFF_FFFF)

        stored_packet = {
          "to_id"          => peer.internal_id,
          "battle_id"      => battle_id,
          "mode"           => "pvp",
          "size"           => effective_size,
          "seed"           => seed,
          "rules"          => duel_rules,
          "party"          => AnilLanRework::Serializer.serialize_party(preview_party),
          "selected_party" => AnilLanRework::Serializer.serialize_party(selected_party)
        }

        wire_packet = stored_packet.dup
        wire_packet["rules"] = public_duel_rules(duel_rules)

        @outgoing_invites[battle_id] = stored_packet

        AnilLanRework.log(
          "request_duel battle_id=#{battle_id} size=#{effective_size} " \
          "rules=#{duel_rules.inspect} " \
          "local_party=#{party_species_names(selected_party).inspect}"
        )

        AnilLanRework.connection.send_packet("battle_invite", wire_packet)
      end

      # ----------------------------------------------------------------------
      # receive_accept — preserva local_party_blob do host
      # ----------------------------------------------------------------------
      alias anil_v2_original_receive_accept receive_accept unless method_defined?(:anil_v2_original_receive_accept)
      def receive_accept(packet)
        battle_id = packet["battle_id"].to_s
        original  = @outgoing_invites.delete(battle_id)
        return unless original

        peer_id = packet["sender_id"].to_s
        peer    = AnilLanRework.players[peer_id]
        peer.party_blob = Array(packet["party"]) if peer && packet["party"]

        pending_rules    = normalize_duel_rules(original["rules"])
        local_party_blob = Array(original["selected_party"] || original["party"])
        foe_party_blob   = Array(packet["selected_party"] || packet["party"])

        AnilLanRework.log(
          "receive_accept battle_id=#{battle_id} " \
          "local=#{party_species_names(AnilLanRework::Serializer.deserialize_party(local_party_blob)).inspect} " \
          "foe=#{party_species_names(AnilLanRework::Serializer.deserialize_party(foe_party_blob)).inspect}"
        )

        @pending_start = {
          :battle_id    => battle_id,
          :peer_id      => peer_id,
          :size         => original["size"].to_i,
          :seed         => original["seed"].to_i,
          :client_index => 0,
          :rules        => pending_rules,
          :party        => foe_party_blob,
          :local_party  => local_party_blob
        }
        AnilLanRework.suppress_peer_interaction!(20)
      end

      # ----------------------------------------------------------------------
      # update_pending_invite — cliente: limita selecao ao tamanho do host
      # e passa selected_party no accept
      # ----------------------------------------------------------------------
      alias anil_v2_original_update_pending_invite update_pending_invite unless method_defined?(:anil_v2_original_update_pending_invite)
      def update_pending_invite
        return unless @pending_invite
        return unless $scene.is_a?(Scene_Map)
        return if $game_temp&.message_window_showing

        invite    = @pending_invite
        @pending_invite = nil
        sender_id = invite["sender_id"].to_s

        peer = AnilLanRework.players[sender_id]
        sender_name = peer && !peer.name.to_s.empty? ? peer.name.to_s : sender_id

        size         = invite["size"].to_i
        invite_rules = normalize_duel_rules(invite["rules"])

        return unless pbConfirmMessage(duel_invite_message(sender_name, size, invite_rules))

        peer.party_blob = Array(invite["party"]) if peer && invite["party"]

        # Party do oponente para o preview (a selected_party que o host escolheu)
        host_selected_blob = Array(invite["selected_party"] || invite["party"])
        host_selected      = AnilLanRework::Serializer.deserialize_party(host_selected_blob)

        local_party = $player.party

        if custom_duel_rules?(invite_rules)
          # Passa o tamanho da party do host como limite para o cliente
          response = prompt_custom_duel_response_sized(
            invite_rules,
            sender_name,
            host_selected,
            size   # <- limite = numero de pokemons que o host escolheu
          )

          unless response
            AnilLanRework.connection.send_packet("battle_decline",
              "to_id" => sender_id, "battle_id" => invite["battle_id"].to_s
            )
            pbMessage(_INTL("O convite de PvP customizado foi cancelado.")) rescue nil
            return
          end

          invite_rules, local_party = response

          if local_party.empty?
            AnilLanRework.connection.send_packet("battle_decline",
              "to_id" => sender_id, "battle_id" => invite["battle_id"].to_s
            )
            pbMessage(_INTL("Nao foi possivel montar a tua equipe para este PvP.")) rescue nil
            return
          end
        end

        local_party_blob   = AnilLanRework::Serializer.serialize_party(local_party)

        AnilLanRework.log(
          "accept_duel battle_id=#{invite['battle_id']} " \
          "local=#{party_species_names(local_party).inspect} " \
          "foe=#{party_species_names(host_selected).inspect}"
        )

        AnilLanRework.connection.send_packet("battle_accept",
          "to_id"          => sender_id,
          "battle_id"      => invite["battle_id"].to_s,
          "party"          => AnilLanRework::Serializer.serialize_party($player.party),
          "selected_party" => local_party_blob
        )

        @pending_start = {
          :battle_id    => invite["battle_id"].to_s,
          :peer_id      => sender_id,
          :size         => size,
          :seed         => invite["seed"].to_i,
          :client_index => 1,
          :rules        => invite_rules,
          :party        => host_selected_blob,  # foe = selected do host
          :local_party  => local_party_blob     # local = o que o cliente escolheu
        }
        AnilLanRework.suppress_peer_interaction!(20)
      end

      # ----------------------------------------------------------------------
      # prompt_custom_duel_response_sized — igual ao original mas com limite
      # de pokemons igual ao que o host escolheu (parametro max_size)
      # ----------------------------------------------------------------------
      def prompt_custom_duel_response_sized(rules, opponent_name, opponent_party, max_size)
        normalized = normalize_duel_rules(rules)
        selection  = choose_custom_duel_party_sized(
          style:         normalized["style"],
          opponent_name: opponent_name,
          opponent_party: opponent_party,
          max_size:      max_size
        )
        return nil unless selection

        order, local_party = selection
        normalized["local_party_order"] = order
        [normalized, local_party]
      end

      # ----------------------------------------------------------------------
      # choose_custom_duel_party_sized — selecao com limite de tamanho
      # ----------------------------------------------------------------------
      def choose_custom_duel_party_sized(style:, opponent_name:, opponent_party:, max_size: 6)
        battle_rules = build_custom_duel_online_rules_sized(style, max_size)
        local_party  = Array($player&.party)
        return nil if local_party.empty?

        unless battle_rules.ruleset.hasRegistrableTeam?(local_party)
          pbMessage(_INTL("Nao tens uma equipe Pokemon valida para esse PvP.")) rescue nil
          return nil
        end

        foe_party = Array(opponent_party)
        if battle_rules.team_preview? && !foe_party.empty?
          CableClub_Scene.new.pbTeamPreview(
            build_preview_trainer(opponent_name),
            foe_party,
            battle_rules.team_preview
          )
        end

        team_order = CableClub.choose_team(battle_rules.ruleset)
        return nil if !team_order || team_order.empty?

        selected_party = party_from_order(team_order)
        return nil if selected_party.empty?

        [team_order, selected_party]
      end

      # ----------------------------------------------------------------------
      # build_custom_duel_online_rules_sized — regras com min/max = max_size
      # ----------------------------------------------------------------------
      def build_custom_duel_online_rules_sized(style, max_size)
        n     = [[max_size.to_i, 1].max, 6].min
        rules = PokemonOnlineRules.new
        rules.setNumberRange(n, n)   # min e max iguais ao host
        rules.addPokemonRule(NonEggRestriction) if defined?(NonEggRestriction)
        case duel_style_from_rules({ "style" => style })
        when "double"
          rules.addBattleRule(DoubleBattle) if defined?(DoubleBattle)
        when "triple"
          rules.addBattleRule(TripleBattle) if defined?(TripleBattle)
        end
        rules.setTeamPreview(30)
        rules
      end

      # ----------------------------------------------------------------------
      # start_pvp_battle — usa local_party_blob desserializado
      # ----------------------------------------------------------------------
      alias anil_v2_original_start_pvp_battle start_pvp_battle unless method_defined?(:anil_v2_original_start_pvp_battle)
      def start_pvp_battle(data)
        peer      = AnilLanRework.players[data[:peer_id].to_s]
        foe_party = AnilLanRework::Serializer.deserialize_party(
          data[:party] || (peer && peer.party_blob)
        )
        return if foe_party.empty?

        trainer_type = GameData::TrainerType.keys.first
        trainer_name = (peer && !peer.name.to_s.empty?) ? peer.name.to_s : "Rival"
        foe_trainer  = begin
          NPCTrainer.new(trainer_name, trainer_type)
        rescue
          Trainer.new(trainer_name, trainer_type)
        end
        foe_trainer.party = foe_party
        foe_trainer.multiplayer_skin = peer.char_name if peer && foe_trainer.respond_to?(:multiplayer_skin)

        local_party_blob = Array(data[:local_party])
        local_party      = AnilLanRework::Serializer.deserialize_party(local_party_blob)
        local_party      = $player.party if local_party.empty?

        AnilLanRework.log(
          "start_pvp_battle battle_id=#{data[:battle_id]} " \
          "client_index=#{data[:client_index]} " \
          "local=#{party_species_names(local_party).inspect} " \
          "foe=#{party_species_names(foe_party).inspect}"
        )

        activate_context(
          battle_id:         data[:battle_id],
          mode:              :pvp,
          client_index:      data[:client_index],
          partner_id:        data[:peer_id],
          seed:              data[:seed],
          rules:             data[:rules],
          foe_party:         foe_trainer.party,
          local_party_blob:  local_party_blob,
          local_party_order: normalize_duel_rules(data[:rules])["local_party_order"]
        )

        battle_style = duel_style_from_rules(data[:rules], data[:size])
        setBattleRule(battle_style) rescue nil

        if TrainerBattle.respond_to?(:start_core)
          TrainerBattle.start_core(foe_trainer)
        elsif TrainerBattle.respond_to?(:mp_orig_start_core)
          TrainerBattle.mp_orig_start_core(foe_trainer)
        end
      rescue => e
        AnilLanRework.log("start_pvp_battle error #{e}")
        $game_temp.clear_battle_rules rescue nil
        remove_partner if respond_to?(:remove_partner)
        clear_context
        AnilLanRework.request_map_graphics_refresh!("pvp_start_error", 3)
        pbMessage(_INTL("O duelo online foi cancelado.")) rescue nil
      end

    end
  end
end

# ------------------------------------------------------------------------------
# BattleCreationHelperMethods — usa selected_pvp_party do ctx (blob negociado)
# ------------------------------------------------------------------------------
if defined?(BattleCreationHelperMethods)
  module BattleCreationHelperMethods
    class << self
      alias anil_v2_orig_set_up_player_trainers set_up_player_trainers unless method_defined?(:anil_v2_orig_set_up_player_trainers)
      
      def set_up_player_trainers(foe_party)
        ctx = AnilLanRework::BattleSync.active_context rescue nil

        if ctx && ctx.mode == :pvp && !Array(ctx.local_party_blob).empty?
          local_party = AnilLanRework::BattleSync.selected_pvp_party(ctx)

          unless local_party.empty?
            trainers, ally_items, _pp, _ps = anil_v2_orig_set_up_player_trainers(foe_party)

            AnilLanRework.log(
              "set_up_player_trainers pvp " \
              "local=#{AnilLanRework::BattleSync.party_species_names(local_party).inspect} " \
              "foe=#{AnilLanRework::BattleSync.party_species_names(foe_party).inspect}"
            )

            return [trainers, ally_items, local_party, [0]]
          end
        end
        
        anil_v2_orig_set_up_player_trainers(foe_party)
      end
    end
  end
end

# ------------------------------------------------------------------------------
# Fix Joiplay: @exit = true apos conectar com sucesso (host e cliente)
# ------------------------------------------------------------------------------
class Scene_MultiplayerLobby_Rework
  def do_join
    set_status(_INTL("A procurar hosts na rede local..."))
    Graphics.update

    hosts     = AnilLanRework.discover_hosts
    chosen    = AnilLanRework.pick_discovered_host(hosts, @server_ip)
    target_ip = @server_ip.to_s

    if chosen
      target_ip  = chosen["ip"].to_s
      @server_ip = target_ip
      write_cfg(IP_CFG, "ip", @server_ip)
      host_label = AnilLanRework.discovered_host_label(chosen)
      msg = hosts.length > 1 ?
        AnilLanRework.ui_format("Foram encontrados {1} hosts LAN.\nA usar: {2}\n\nA ligar em {3}...", hosts.length, host_label, target_ip) :
        AnilLanRework.ui_format("Host encontrado: {1}\n\nA ligar em {2}...", host_label, target_ip)
      set_status(msg)
    else
      set_status(AnilLanRework.ui_format("Nenhum host respondeu.\nA ligar em {1}...", target_ip))
    end
    Graphics.update

    ok = begin
      AnilLanRework.connect(target_ip, @player_id, @player_name, @player_char, false)
    rescue => e
      AnilLanRework.log("join connect error #{e.class}: #{e.message}"); false
    end

    if ok
      @action_succeeded = true
      remember_connected_session(target_ip, chosen)
      set_status(_INTL("Ligado ao rework LAN."))
      Graphics.update
      AnilLanRework.request_map_graphics_refresh!("join_connect", 3)
      AnilLanRework.schedule_delayed_map_refresh!("join_connect_patch", 2.0, 3)
      $scene = Scene_Map.new if $joiplay
      sleep(1.0) unless $joiplay
      @exit = true
    else
      set_status(AnilLanRework.ui_format("ERRO: {1}\n\nPressiona X/Z para fechar.", AnilLanRework.last_error_message.to_s))
    end
  end

  def do_host
    set_status(_INTL("A iniciar servidor local do rework..."))
    Graphics.update

    unless @server_thread&.alive?
      server_error = nil
      @server_thread = Thread.new do
        begin
          LanCableReworkServer.new.run
        rescue => e
          server_error = "#{e.class}: #{e.message}"
          AnilLanRework.log("server thread error #{e.class}: #{e.message}")
        end
      end

      if $joiplay
        sleep(0.5)
        unless @server_thread.alive?
          set_status(AnilLanRework.ui_format("ERRO: servidor nao iniciou.\n{1}\n\nPressiona X/Z.", server_error || "thread morreu"))
          return
        end
      else
        ready = false; probe_error = nil; t0 = Time.now.to_f
        while Time.now.to_f - t0 < 3.0
          break unless @server_thread&.alive?
          begin
            TCPSocket.new("127.0.0.1", AnilLanRework::SERVER_PORT).close
            ready = true
            break
          rescue => e
            probe_error = e.message
            sleep(0.05)
          end
        end
        unless ready
          detail = server_error ? "thread=#{server_error}" : probe_error ? "probe=#{probe_error}" : "timeout"
          set_status(AnilLanRework.ui_format("ERRO: servidor nao iniciou na porta {1}.\n{2}\n\nPressiona X/Z.", AnilLanRework::SERVER_PORT, detail))
          return
        end
      end
    end

    ok = begin
      AnilLanRework.connect("127.0.0.1", @player_id, @player_name, @player_char, true)
    rescue => e
      AnilLanRework.log("host connect error #{e.class}: #{e.message}"); false
    end

    if ok
      @action_succeeded = true
      set_status(AnilLanRework.ui_format("Servidor iniciado! Voce e o host.\nIPs locais: {1}", AnilLanRework.local_ip_summary))
      Graphics.update
      AnilLanRework.request_map_graphics_refresh!("host_connect", 4)
      AnilLanRework.schedule_delayed_map_refresh!("host_connect_patch", 2.0, 4)
      $scene = Scene_Map.new if $joiplay
      sleep(1.0) unless $joiplay
      @exit = true
    else
      set_status(AnilLanRework.ui_format("ERRO: {1}\n\nPressiona X/Z para fechar.", AnilLanRework.last_error_message.to_s))
    end
  end
end

#===============================================================================
# AnilLanRework — Battle Freeze & Connection Patch
# Corrige os travamentos por turno sem alterar a lógica de batalha.
#===============================================================================

module AnilLanRework
  @battle_wait_depth = 0

  class << self
    attr_accessor :battle_wait_depth

    def in_battle_wait?
      @battle_wait_depth.to_i > 0
    end

    def enter_battle_wait!
      @battle_wait_depth = @battle_wait_depth.to_i + 1
    end

    def leave_battle_wait!
      @battle_wait_depth = [@battle_wait_depth.to_i - 1, 0].max
    end
  end
end


class << Graphics
  alias anil_freeze_patch_original_graphics_update update unless method_defined?(:anil_freeze_patch_original_graphics_update)

  def update
    if AnilLanRework.enabled? && AnilLanRework.connected?
      if @anil_rework_updating
        begin
          conn = AnilLanRework.connection
          if conn && conn.connected?
            conn.read_packets rescue nil
            if (Graphics.frame_count % AnilLanRework::KEEPALIVE_TICK).zero?
              conn.send_packet("ping") rescue nil
              conn.flush_batch rescue nil
            end
          end
        rescue
        end
      elsif AnilLanRework.in_battle_wait?
        begin
          conn = AnilLanRework.connection
          if conn && conn.connected?
            conn.read_packets rescue nil
            conn.flush_batch rescue nil
          end
        rescue
        end
      else
        @anil_rework_updating = true
        begin
          AnilLanRework::Router.tick
          unless $game_temp&.in_battle
            AnilLanRework::BattleSync.update_pending_coop_invite
          end
        rescue => e
          AnilLanRework.log("graphics network update error #{e.class}: #{e.message}")
        ensure
          @anil_rework_updating = false
        end
      end
    end
    anil_freeze_patch_original_graphics_update
  end
end


module AnilLanRework
  module BattleSync
    def self.with_battle_wait
      AnilLanRework.enter_battle_wait!
      yield
    ensure
      AnilLanRework.leave_battle_wait!
    end

    class << self
      alias anil_freeze_patch_original_wait_for_remote_actions wait_for_remote_actions unless method_defined?(:anil_freeze_patch_original_wait_for_remote_actions)
      alias anil_freeze_patch_original_wait_for_remote_foe_action wait_for_remote_foe_action unless method_defined?(:anil_freeze_patch_original_wait_for_remote_foe_action)
      alias anil_freeze_patch_original_wait_for_remote_hp_event wait_for_remote_hp_event unless method_defined?(:anil_freeze_patch_original_wait_for_remote_hp_event)
      alias anil_freeze_patch_original_wait_for_remote_foe_turn wait_for_remote_foe_turn unless method_defined?(:anil_freeze_patch_original_wait_for_remote_foe_turn)
      alias anil_freeze_patch_original_wait_for_remote_called_move wait_for_remote_called_move unless method_defined?(:anil_freeze_patch_original_wait_for_remote_called_move)
      alias anil_freeze_patch_original_wait_for_remote_capture_result wait_for_remote_capture_result unless method_defined?(:anil_freeze_patch_original_wait_for_remote_capture_result)
      alias anil_freeze_patch_original_wait_for_remote_manual_lock wait_for_remote_manual_lock unless method_defined?(:anil_freeze_patch_original_wait_for_remote_manual_lock)
      alias anil_freeze_patch_original_wait_for_remote_turn wait_for_remote_turn unless method_defined?(:anil_freeze_patch_original_wait_for_remote_turn)
      alias anil_freeze_patch_original_wait_for_remote_turn_hash wait_for_remote_turn_hash unless method_defined?(:anil_freeze_patch_original_wait_for_remote_turn_hash)
      alias anil_freeze_patch_original_wait_for_remote_switch wait_for_remote_switch unless method_defined?(:anil_freeze_patch_original_wait_for_remote_switch)
      alias anil_freeze_patch_original_send_manual_lock_state send_manual_lock_state unless method_defined?(:anil_freeze_patch_original_send_manual_lock_state)
      alias anil_freeze_patch_original_apply_remote_manual_lock_packet apply_remote_manual_lock_packet unless method_defined?(:anil_freeze_patch_original_apply_remote_manual_lock_packet)
      alias anil_freeze_patch_original_send_pvp_turn_hash send_pvp_turn_hash unless method_defined?(:anil_freeze_patch_original_send_pvp_turn_hash)
      alias anil_freeze_patch_original_queue_remote_turn_hash queue_remote_turn_hash unless method_defined?(:anil_freeze_patch_original_queue_remote_turn_hash)
      alias anil_freeze_patch_original_flush_remote_status_events flush_remote_status_events unless method_defined?(:anil_freeze_patch_original_flush_remote_status_events)

      def anil_freeze_patch_wait_deadlines(timeout = nil)
        effective_timeout = timeout.to_f
        effective_timeout = AnilLanRework::TURN_TIMEOUT.to_f if effective_timeout <= 0
        started = Time.now.to_f
        absolute_deadline = started + (effective_timeout * 2.0)
        [started, effective_timeout, absolute_deadline]
      rescue
        started = Time.now.to_f
        [started, AnilLanRework::TURN_TIMEOUT.to_f, started + (AnilLanRework::TURN_TIMEOUT.to_f * 2.0)]
      end

      def anil_freeze_patch_wait_timed_out?(started, timeout, absolute_deadline)
        now = Time.now.to_f
        return true if absolute_deadline && now >= absolute_deadline
        return false if !timeout || timeout.to_f <= 0
        (now - started) >= timeout.to_f
      rescue
        false
      end

      def anil_freeze_patch_context_details(ctx = nil)
        ctx ||= @active_context
        battle = ctx && ctx.battle
        turn = battle ? (battle.turnCount.to_i rescue "nil") : "nil"
        "battle_id=#{ctx&.battle_id || 'nil'} mode=#{ctx&.mode || 'nil'} client_index=#{ctx&.client_index || 'nil'} turn=#{turn}"
      rescue
        "battle_id=nil mode=nil client_index=nil turn=nil"
      end

      def anil_freeze_patch_log_pvp_wait(label, message, ctx = nil)
        ctx ||= @active_context
        return unless ctx && ctx.mode == :pvp
        AnilLanRework.log("#{label} #{anil_freeze_patch_context_details(ctx)} #{message}")
      rescue
      end

      def send_manual_lock_state(locked, reason = nil)
        ctx = @active_context
        if ctx && ctx.mode == :pvp
          AnilLanRework.log(
            "pvp manual lock tx #{anil_freeze_patch_context_details(ctx)} locked=#{locked ? true : false} reason=#{reason || 'none'}"
          )
        end
        anil_freeze_patch_original_send_manual_lock_state(locked, reason)
      end

      def apply_remote_manual_lock_packet(packet, ctx = nil)
        result = anil_freeze_patch_original_apply_remote_manual_lock_packet(packet, ctx)
        active_ctx = ctx || @active_context
        if active_ctx && active_ctx.mode == :pvp && packet.is_a?(Hash)
          reason = packet["reason"].to_s
          reason = "none" if reason.empty?
          AnilLanRework.log(
            "pvp manual lock rx #{anil_freeze_patch_context_details(active_ctx)} locked=#{packet['locked'] == true} reason=#{reason}"
          )
        end
        result
      end

      def send_pvp_turn_hash(battle)
        state_hash = anil_freeze_patch_original_send_pvp_turn_hash(battle)
        ctx = @active_context
        if state_hash && ctx && ctx.mode == :pvp
          turn = battle ? (battle.turnCount.to_i rescue 0) : 0
          AnilLanRework.log(
            "pvp turn hash tx #{anil_freeze_patch_context_details(ctx)} expected_turn=#{turn} state_hash=#{state_hash}"
          )
        end
        state_hash
      end

      def queue_remote_turn_hash(packet)
        if packet.is_a?(Hash)
          ctx = @active_context
          battle_id = packet["battle_id"].to_s
          if ctx && ctx.mode == :pvp && ctx.battle_id.to_s == battle_id
            AnilLanRework.log(
              "pvp turn hash rx #{anil_freeze_patch_context_details(ctx)} packet_turn=#{packet['turn'].to_i} state_hash=#{packet['state_hash'].to_i & 0xFFFFFFFF}"
            )
          end
        end
        anil_freeze_patch_original_queue_remote_turn_hash(packet)
      end

      def wait_for_remote_actions(waiting_text = nil)
        with_battle_wait { anil_freeze_patch_original_wait_for_remote_actions(waiting_text) }
      end

      def wait_for_remote_foe_action(idx_battler, waiting_text = nil)
        with_battle_wait { anil_freeze_patch_original_wait_for_remote_foe_action(idx_battler, waiting_text) }
      end

      def wait_for_remote_hp_event(idx_battler, hp_kind, timeout = nil)
        timeout ||= AnilLanRework::TURN_TIMEOUT
        with_battle_wait do
          started, effective_timeout, absolute_deadline = anil_freeze_patch_wait_deadlines(timeout)
          loop do
            packet = extract_valid_remote_hp_event(idx_battler, hp_kind)
            return packet if packet
            return nil unless AnilLanRework.connected?

            if AnilLanRework::BattleSync.remote_manual_lock?
              started = Time.now.to_f
            end

            if anil_freeze_patch_wait_timed_out?(started, effective_timeout, absolute_deadline)
              AnilLanRework.log(
                "battle hp wait timeout #{anil_freeze_patch_context_details} battler=#{idx_battler} kind=#{hp_kind} " \
                "manual_lock=#{AnilLanRework::BattleSync.remote_manual_lock?} absolute=#{Time.now.to_f >= absolute_deadline}"
              )
              return nil
            end
            AnilLanRework.connection.tick
            AnilLanRework.connection.drain { |remote_packet| AnilLanRework::Router.route_packet(remote_packet) }
            flush_remote_status_events_safe
            packet = extract_valid_remote_hp_event(idx_battler, hp_kind)
            return packet if packet
            if @active_context && !@active_context.pending_status_events.empty?
              return :authoritative_none
            end
            Graphics.update rescue nil
            Input.update rescue nil
          end
        end
      end

      def wait_for_remote_foe_turn
        with_battle_wait { anil_freeze_patch_original_wait_for_remote_foe_turn }
      end

      def wait_for_remote_called_move(idx_battler)
        with_battle_wait do
          started = Time.now.to_f
          loop do
            packet = next_remote_called_move(idx_battler)
            return packet if packet
            return nil unless AnilLanRework.connected?

            if AnilLanRework::BattleSync.remote_manual_lock?
              started = Time.now.to_f
            end

            return nil if Time.now.to_f - started >= AnilLanRework::TURN_TIMEOUT
            pump_network
            flush_remote_status_events_safe
            consume_remote_text_steps(@active_context)
            Graphics.update rescue nil
            Input.update rescue nil
          end
        end
      end

      def wait_for_remote_capture_result(idx_battler)
        with_battle_wait do
          started, effective_timeout, absolute_deadline = anil_freeze_patch_wait_deadlines(AnilLanRework::TURN_TIMEOUT)
          loop do
            packet = next_remote_capture_result(idx_battler)
            return packet if packet
            return nil unless AnilLanRework.connected?

            if AnilLanRework::BattleSync.remote_manual_lock?
              started = Time.now.to_f
            end

            if anil_freeze_patch_wait_timed_out?(started, effective_timeout, absolute_deadline)
              AnilLanRework.log(
                "battle capture wait timeout #{anil_freeze_patch_context_details} battler=#{idx_battler} " \
                "manual_lock=#{AnilLanRework::BattleSync.remote_manual_lock?} absolute=#{Time.now.to_f >= absolute_deadline}"
              )
              return nil
            end
            pump_network
            flush_remote_status_events_safe
            consume_remote_text_steps(@active_context)
            Graphics.update rescue nil
            Input.update rescue nil
          end
        end
      end

      def wait_for_remote_manual_lock(waiting_text = nil, timeout = AnilLanRework::TURN_TIMEOUT)
        ctx = @active_context
        return false unless manual_lock_supported?(ctx)
        return false if local_manual_lock?(ctx)
        pump_network
        return false unless remote_manual_lock?(ctx)
        viewport, window = build_wait_window(waiting_text || manual_wait_text)
        started, effective_timeout, absolute_deadline = anil_freeze_patch_wait_deadlines(timeout)
        anil_freeze_patch_log_pvp_wait(
          "pvp manual lock wait start",
          "reason=#{ctx.instance_variable_get(:@anil_remote_manual_reason) || 'none'} timeout=#{effective_timeout}"
        )
        with_battle_wait do
          loop do
            pump_network
            break unless remote_manual_lock?(ctx)
            break unless AnilLanRework.connected?
            if anil_freeze_patch_wait_timed_out?(started, effective_timeout, absolute_deadline)
              anil_freeze_patch_log_pvp_wait(
                "pvp manual lock wait timeout",
                "reason=#{ctx.instance_variable_get(:@anil_remote_manual_reason) || 'none'} absolute=#{Time.now.to_f >= absolute_deadline}"
              )
              break
            end
            Graphics.update rescue nil
            Input.update rescue nil
            window.update rescue nil
          end
        end
        still_locked = remote_manual_lock?(ctx)
        anil_freeze_patch_log_pvp_wait(
          "pvp manual lock wait end",
          "still_locked=#{still_locked} reason=#{ctx.instance_variable_get(:@anil_remote_manual_reason) || 'none'}"
        )
        still_locked
      ensure
        dispose_wait_window(viewport, window)
      end

      def wait_for_remote_turn
        started, effective_timeout, absolute_deadline = anil_freeze_patch_wait_deadlines(AnilLanRework::TURN_TIMEOUT)
        base_text = wait_text_for_remote_turn
        viewport, window = build_wait_window(base_text)
        anil_freeze_patch_log_pvp_wait("pvp wait remote turn start", "timeout=#{effective_timeout}")
        with_battle_wait do
          loop do
            pump_network
            flush_remote_party_refresh
            packet = next_remote_turn
            if packet
              choices = Array(packet["choices"]).length
              anil_freeze_patch_log_pvp_wait("pvp wait remote turn recv", "choices=#{choices}")
              return packet
            end
            return nil unless AnilLanRework.connected?

            if remote_manual_lock?
              started = Time.now.to_f
              window.text = manual_wait_text if window
            elsif window && window.text != base_text
              window.text = base_text
            end

            if anil_freeze_patch_wait_timed_out?(started, effective_timeout, absolute_deadline)
              anil_freeze_patch_log_pvp_wait(
                "pvp wait remote turn timeout",
                "pending_turns=#{@active_context&.pending_turns&.length || 0} manual_lock=#{remote_manual_lock?} absolute=#{Time.now.to_f >= absolute_deadline}"
              )
              return nil
            end
            Graphics.update rescue nil
            Input.update rescue nil
            window.update rescue nil
          end
        end
      ensure
        dispose_wait_window(viewport, window)
      end

      def wait_for_remote_turn_hash(expected_turn)
        started, effective_timeout, absolute_deadline = anil_freeze_patch_wait_deadlines(AnilLanRework::TURN_TIMEOUT)
        viewport, window = build_wait_window(wait_text_for_turn_hash)
        anil_freeze_patch_log_pvp_wait("pvp wait turn hash start", "expected_turn=#{expected_turn} timeout=#{effective_timeout}")
        with_battle_wait do
          loop do
            pump_network
            packet = next_remote_turn_hash(expected_turn)
            if packet
              anil_freeze_patch_log_pvp_wait(
                "pvp wait turn hash recv",
                "expected_turn=#{expected_turn} packet_turn=#{packet['turn'].to_i} state_hash=#{packet['state_hash'].to_i & 0xFFFFFFFF}"
              )
              return packet
            end
            return nil unless AnilLanRework.connected?
            if anil_freeze_patch_wait_timed_out?(started, effective_timeout, absolute_deadline)
              anil_freeze_patch_log_pvp_wait(
                "pvp wait turn hash timeout",
                "expected_turn=#{expected_turn} pending_hashes=#{@active_context&.pending_turn_hashes&.length || 0} absolute=#{Time.now.to_f >= absolute_deadline}"
              )
              return nil
            end
            Graphics.update rescue nil
            Input.update rescue nil
            window.update rescue nil
          end
        end
      ensure
        dispose_wait_window(viewport, window)
      end

      def wait_for_remote_switch(expected_slot = nil)
        with_battle_wait { anil_freeze_patch_original_wait_for_remote_switch(expected_slot) }
      end

      def flush_remote_status_events_safe
        ctx = @active_context
        battle = ctx && ctx.battle
        return unless ctx && battle
        return if !ctx.pending_status_events || ctx.pending_status_events.empty?
        until ctx.pending_status_events.empty?
          packet = ctx.pending_status_events.shift
          if packet.is_a?(Hash) && (packet["battlers"] || packet["positions"] || packet["sides"] || packet["field"])
            apply_remote_status_snapshot(battle, packet)
          else
            apply_legacy_remote_status_packet(battle, packet)
          end
        end
        ctx.pending_party_refresh = true
      end

      def flush_remote_status_events
        anil_freeze_patch_original_flush_remote_status_events
      end
    end
  end
end

module AnilLanRework
  module BattleSync
    class << self
      alias anil_freeze_patch_original_pump_network pump_network unless method_defined?(:anil_freeze_patch_original_pump_network)

      def pump_network
        return unless AnilLanRework.connected?
        AnilLanRework.connection.tick
        AnilLanRework.connection.drain { |packet| AnilLanRework::Router.route_packet(packet) }
        consume_remote_text_steps
        consume_remote_text_states
        if AnilLanRework.in_battle_wait?
          flush_remote_status_events_safe
        else
          flush_remote_status_events
        end
      end
    end
  end
end

if defined?(Battle)
  class Battle
    alias anil_freeze_patch_original_pbGainExpOne_v2 pbGainExpOne unless method_defined?(:anil_freeze_patch_original_pbGainExpOne_v2)

    def pbGainExpOne(idxParty, defeatedBattler, numPartic, expShare, expAll, showMessages = true)
      ctx = AnilLanRework::BattleSync.active_context rescue nil
      return nil if ctx && ctx.mode == :pvp
      pkmn = pbParty(0)[idxParty] rescue nil
      before_blob  = pkmn ? AnilLanRework::Serializer.serialize_pokemon(pkmn) : nil
      before_level = pkmn ? pkmn.level.to_i : 0
      result = anil_freeze_patch_original_pbGainExpOne_v2(idxParty, defeatedBattler, numPartic, expShare, expAll, showMessages)
      pkmn = pbParty(0)[idxParty] rescue nil
      after_blob  = pkmn ? AnilLanRework::Serializer.serialize_pokemon(pkmn) : nil
      after_level = pkmn ? pkmn.level.to_i : before_level
      leveled_up  = after_level > before_level
      if leveled_up && AnilLanRework.connected?
        if ctx && ctx.mode == :coop
          party_sync = AnilLanRework::Serializer.serialize_party($player.party)
          AnilLanRework.connection.send_packet("battle_action",
            "to_id"      => ctx.partner_id,
            "battle_id"  => ctx.battle_id,
            "actions"    => [],
            "party_sync" => party_sync
          )
        end
      else
        AnilLanRework::BattleSync.sync_party_if_needed(before_blob, after_blob, false)
      end
      result
    end
  end
end

if defined?(Battle)
  class Battle
    alias anil_phase_probe_original_pbCommandPhase pbCommandPhase unless method_defined?(:anil_phase_probe_original_pbCommandPhase)
    alias anil_phase_probe_original_pbAttackPhase pbAttackPhase unless method_defined?(:anil_phase_probe_original_pbAttackPhase)
    alias anil_phase_probe_original_pbEndOfRoundPhase pbEndOfRoundPhase unless method_defined?(:anil_phase_probe_original_pbEndOfRoundPhase)
    alias anil_phase_probe_original_pbEORSwitch pbEORSwitch unless method_defined?(:anil_phase_probe_original_pbEORSwitch)
    alias anil_phase_probe_original_pbSwitchInBetween pbSwitchInBetween unless method_defined?(:anil_phase_probe_original_pbSwitchInBetween)
    alias anil_phase_probe_original_pbGetReplacementPokemonIndex pbGetReplacementPokemonIndex unless method_defined?(:anil_phase_probe_original_pbGetReplacementPokemonIndex)
    alias anil_phase_probe_original_pbJudge pbJudge unless method_defined?(:anil_phase_probe_original_pbJudge)

    def anil_phase_probe_ctx
      AnilLanRework::BattleSync.active_context rescue nil
    end

    def anil_phase_probe_pvp?
      ctx = anil_phase_probe_ctx
      ctx && ctx.mode == :pvp
    rescue
      false
    end

    def anil_phase_probe_battlers
      @battlers.compact.map do |b|
        name = (b.pokemon&.name || b.name rescue "?").to_s
        status = (b.status || :NONE).to_s rescue "NONE"
        fainted = b.fainted? rescue false
        "#{b.index}:#{name}:#{b.hp}/#{b.totalhp}:#{status}:#{fainted ? 'KO' : 'UP'}"
      end.join(" | ")
    rescue
      "battlers=unavailable"
    end

    def anil_phase_probe_log(label, extra = nil)
      ctx = anil_phase_probe_ctx
      return unless ctx && ctx.mode == :pvp
      turn = self.turnCount.to_i rescue 0
      decision = @decision rescue nil
      suffix = extra.to_s
      suffix = " #{suffix}" unless suffix.empty?
      AnilLanRework.log(
        "#{label} battle_id=#{ctx.battle_id} client_index=#{ctx.client_index} turn=#{turn} decision=#{decision.inspect}#{suffix}"
      )
    rescue => e
      AnilLanRework.log("phase probe log error #{e.class}: #{e.message}")
    end

    def pbCommandPhase(*args)
      anil_phase_probe_log("pvp phase enter pbCommandPhase", "battlers=#{anil_phase_probe_battlers}") if anil_phase_probe_pvp?
      if anil_phase_probe_pvp?
        # Wrap the entire command phase in a manual lock to prevent the remote
        # peer from timing out while the local player is choosing moves.
        AnilLanRework::BattleSync.with_manual_lock("command_phase") do
          anil_phase_probe_original_pbCommandPhase(*args)
        end
      else
        anil_phase_probe_original_pbCommandPhase(*args)
      end
      anil_phase_probe_log("pvp phase exit pbCommandPhase", "battlers=#{anil_phase_probe_battlers}") if anil_phase_probe_pvp?
    end

    def pbAttackPhase(*args)
      anil_phase_probe_log("pvp phase enter pbAttackPhase", "battlers=#{anil_phase_probe_battlers}") if anil_phase_probe_pvp?
      result = anil_phase_probe_original_pbAttackPhase(*args)
      anil_phase_probe_log("pvp phase exit pbAttackPhase", "battlers=#{anil_phase_probe_battlers}") if anil_phase_probe_pvp?
      result
    end

    def pbEndOfRoundPhase(*args)
      anil_phase_probe_log("pvp phase enter pbEndOfRoundPhase", "battlers=#{anil_phase_probe_battlers}") if anil_phase_probe_pvp?
      result = anil_phase_probe_original_pbEndOfRoundPhase(*args)
      anil_phase_probe_log("pvp phase exit pbEndOfRoundPhase", "battlers=#{anil_phase_probe_battlers}") if anil_phase_probe_pvp?
      result
    end

    def pbEORSwitch(favorDraws = false)
      anil_phase_probe_log(
        "pvp phase enter pbEORSwitch",
        "favorDraws=#{favorDraws ? true : false} battlers=#{anil_phase_probe_battlers}"
      ) if anil_phase_probe_pvp?
      result = anil_phase_probe_original_pbEORSwitch(favorDraws)
      anil_phase_probe_log("pvp phase exit pbEORSwitch", "battlers=#{anil_phase_probe_battlers}") if anil_phase_probe_pvp?
      result
    end

    def pbSwitchInBetween(idxBattler, checkLaxOnly = false, canCancel = false)
      anil_phase_probe_log(
        "pvp switch enter pbSwitchInBetween",
        "idxBattler=#{idxBattler} checkLaxOnly=#{checkLaxOnly ? true : false} canCancel=#{canCancel ? true : false}"
      ) if anil_phase_probe_pvp?
      if anil_phase_probe_pvp? && pbOwnedByPlayer?(idxBattler)
        # Prevent the remote peer from timing out while we are in the party menu.
        result = AnilLanRework::BattleSync.with_manual_lock("switch_prompt") do
          anil_phase_probe_original_pbSwitchInBetween(idxBattler, checkLaxOnly, canCancel)
        end
      else
        result = anil_phase_probe_original_pbSwitchInBetween(idxBattler, checkLaxOnly, canCancel)
      end
      anil_phase_probe_log(
        "pvp switch exit pbSwitchInBetween",
        "idxBattler=#{idxBattler} result=#{result.inspect}"
      ) if anil_phase_probe_pvp?
      result
    end

    def pbGetReplacementPokemonIndex(idxBattler, random = false)
      anil_phase_probe_log(
        "pvp switch enter pbGetReplacementPokemonIndex",
        "idxBattler=#{idxBattler} random=#{random ? true : false}"
      ) if anil_phase_probe_pvp?
      result = anil_phase_probe_original_pbGetReplacementPokemonIndex(idxBattler, random)
      anil_phase_probe_log(
        "pvp switch exit pbGetReplacementPokemonIndex",
        "idxBattler=#{idxBattler} random=#{random ? true : false} result=#{result.inspect}"
      ) if anil_phase_probe_pvp?
      result
    end

    def pbJudge(*args)
      anil_phase_probe_log("pvp judge enter pbJudge", "battlers=#{anil_phase_probe_battlers}") if anil_phase_probe_pvp?
      result = anil_phase_probe_original_pbJudge(*args)
      anil_phase_probe_log("pvp judge exit pbJudge", "battlers=#{anil_phase_probe_battlers}") if anil_phase_probe_pvp?
      result
    end
  end
end

unless defined?(LanCableReworkServer) && LanCableReworkServer.method_defined?(:anil_freeze_patch_reuseaddr_applied)
  class LanCableReworkServer
    alias anil_freeze_patch_original_run run unless method_defined?(:anil_freeze_patch_original_run)
    def anil_freeze_patch_reuseaddr_applied; true; end
    def run
      unless @server_socket
        @server_socket = TCPServer.new("0.0.0.0", AnilLanRework::SERVER_PORT)
        @server_socket.setsockopt(Socket::SOL_SOCKET, Socket::SO_REUSEADDR, true) rescue nil
      end
      start_discovery_listener
      AnilLanRework.log("embedded server listening port=#{AnilLanRework::SERVER_PORT} (freeze-patch)")
      loop do
        socket = @server_socket.accept
        Thread.new(socket) { |client_socket| handle_client(client_socket) }
      end
    end
  end
end

module AnilLanRework
  module BattleSync
    class << self
      alias anil_freeze_patch_original_sync_message_step sync_message_step unless method_defined?(:anil_freeze_patch_original_sync_message_step)

      def sync_message_step(message = nil)
        ctx = @active_context
        return message unless ctx && [:pvp, :coop].include?(ctx.mode) && AnilLanRework.connected?
        consume_remote_text_steps(ctx)
        ctx.local_text_step = ctx.local_text_step.to_i + 1
        local_step = ctx.local_text_step.to_i
        normalized_message = normalize_text_step_message(message)
        AnilLanRework.connection.send_packet("battle_text_step",
          "to_id"     => ctx.partner_id,
          "battle_id" => ctx.battle_id,
          "step"      => local_step,
          "message"   => message.to_s,
          "msg_key"   => normalized_message
        )
        minimum_remote_step = local_step - text_lead_limit(ctx)
        return message if minimum_remote_step <= 0
        return message if ctx.remote_text_step.to_i >= minimum_remote_step
        started = Time.now.to_f
        effective_timeout = [AnilLanRework::LAN_BATTLE_TEXT_SYNC_TIMEOUT.to_f, 3.0].min
        with_battle_wait do
          while ctx.remote_text_step.to_i < minimum_remote_step
            break unless AnilLanRework.connected?
            break if Time.now.to_f - started >= effective_timeout
            pump_network
            flush_remote_status_events_safe
            consume_remote_text_steps(ctx)
            Graphics.update rescue nil
            Input.update rescue nil
          end
        end
        remote_packet = ctx.remote_text_packets[local_step] rescue nil
        resolved_message = message
        if remote_packet
          remote_key = remote_packet["msg_key"].to_s
          remote_message = remote_packet["message"].to_s
          if !normalized_message.empty? && !remote_key.empty? && remote_key != normalized_message
            if ctx.mode == :coop && !authoritative_text_sender?(ctx) && !remote_message.empty?
              resolved_message = remote_message
            end
          end
        end
        resolved_message
      rescue => e
        AnilLanRework.log("battle text sync error #{e.class}: #{e.message}")
        message
      end
    end
    module_function :wait_for_remote_hp_event
  end
end

AnilLanRework.log("AnilLanRework_BattleFreezePatch loaded OK")

#===============================================================================
# AnilLanRework — Battle Animation Sync Patch
# Garante que o cliente receba e processe pacotes de HP durante animações de itens.
#===============================================================================
if defined?(Battle) && defined?(Battle::Scene)
  class Battle::Scene
    alias anil_item_fix_pbUpdateSpritesets pbUpdateSpritesets unless method_defined?(:anil_item_fix_pbUpdateSpritesets)

    def pbUpdateSpritesets
      anil_item_fix_pbUpdateSpritesets
      ctx = AnilLanRework::BattleSync.active_context rescue nil
      return unless ctx && ctx.mode == :coop && AnilLanRework.connected?
      AnilLanRework::BattleSync.pump_network rescue nil
      AnilLanRework::BattleSync.flush_remote_status_events_safe rescue nil
    end
  end
end
