#===============================================================================
# Multiplayer Anil Cable Rework
# Active compiled build.
# This file is the current multiplayer runtime source.
#===============================================================================
require "socket"

module AnilLanPureJSON
  module_function

  def normalize_string(value)
    text = value.to_s.dup
    begin
      utf8 = text.dup.force_encoding(Encoding::UTF_8)
      return utf8 if utf8.valid_encoding?
    rescue
    end
    begin
      return text.encode(Encoding::UTF_8, invalid: :replace, undef: :replace, replace: "?")
    rescue
    end
    text.force_encoding(Encoding::UTF_8) rescue nil
    text
  end

  def deep_normalize(value)
    case value
    when Hash
      normalized = {}
      value.each { |k, v| normalized[normalize_string(k)] = deep_normalize(v) }
      normalized
    when Array
      value.map { |item| deep_normalize(item) }
    when String
      normalize_string(value)
    else
      value
    end
  end

  def escape_string(value)
    normalize_string(value).gsub('\\', '\\\\\\\\').gsub('"', '\\"').gsub("\n", '\\n').gsub("\r", '')
  end

  def encode(obj)
    case obj
    when Hash
      "{" + obj.map { |k, v| "\"#{escape_string(k)}\":#{encode(v)}" }.join(",") + "}"
    when Array
      "[" + obj.map { |v| encode(v) }.join(",") + "]"
    when String
      "\"#{escape_string(obj)}\""
    when Integer, Float
      obj.to_s
    when true
      "true"
    when false
      "false"
    when NilClass
      "null"
    else
      "\"#{escape_string(obj.to_s)}\""
    end
  end

  def decode(str)
    return nil if str.nil? || str.strip.empty?
    begin
      deep_normalize(parse_container(str.strip))
    rescue
      nil
    end
  end

  def parse_container(source)
    case source[0]
    when "{"
      result = {}
      source = source[1..-2].to_s.strip
      until source.empty?
        match = source.match(/\A"((?:[^"\\]|\\.)*)"\s*:\s*/)
        break unless match
        key = normalize_string(match[1].gsub('\\"', '"').gsub('\\n', "\n").gsub('\\\\', '\\'))
        source = match.post_match
        value, source = decode_value(source)
        result[key] = value
        source = source.lstrip.sub(/\A,/, "").lstrip
      end
      result
    when "["
      result = []
      source = source[1..-2].to_s.strip
      until source.empty?
        value, source = decode_value(source)
        result << value
        source = source.lstrip.sub(/\A,/, "").lstrip
      end
      result
    else
      decode_value(source)[0]
    end
  end

  def decode_value(source)
    source = source.to_s.lstrip
    if source.start_with?('"')
      match = source.match(/\A"((?:[^"\\]|\\.)*)"/)
      return [nil, source] unless match
      value = normalize_string(match[1].gsub('\\"', '"').gsub('\\n', "\n").gsub('\\\\', '\\'))
      [value, source[match[0].length..-1]]
    elsif source.start_with?("{") || source.start_with?("[")
      open_c  = source[0]
      close_c = (open_c == "{") ? "}" : "]"
      depth   = 0
      i       = 0
      in_str  = false
      escape  = false
      source.each_char do |ch|
        if escape
          escape = false
        elsif ch == "\\" && in_str
          escape = true
        elsif ch == '"'
          in_str = !in_str
        elsif !in_str
          depth += 1 if ch == open_c
          depth -= 1 if ch == close_c
        end
        i += 1
        break if depth == 0
      end
      [parse_container(source[0...i]), source[i..-1]]
    elsif source.start_with?("true")
      [true, source[4..-1]]
    elsif source.start_with?("false")
      [false, source[5..-1]]
    elsif source.start_with?("null")
      [nil, source[4..-1]]
    else
      match = source.match(/\A-?[\d]+(?:\.[\d]+)?/)
      return [nil, source] unless match
      value = match[0].include?(".") ? match[0].to_f : match[0].to_i
      [value, source[match[0].length..-1]]
    end
  end
end

# ==============================================================================
# 5. ANUNCIOS PASSIVOS DE HABILIDADE EM BATALHAS ONLINE
#    Alguns textos/splashes de habilidade nao alteram a logica da batalha, mas
#    podem aparecer em ordem diferente entre os clientes e abrir dessync visual.
#    Aqui silenciamos os anuncios mais problematicos no LAN e mantemos apenas os
#    efeitos mecanicos.
# ==============================================================================
module AnilLanRework
  module BattleSync
    unless const_defined?(:LAN_PASSIVE_ABILITY_TEXT_SUPPRESSIONS)
      LAN_PASSIVE_ABILITY_TEXT_SUPPRESSIONS = [
        :OVERGROW, :TORRENT, :BLAZE, :SWARM, :SOBRECARGA
      ].freeze
    end

    unless const_defined?(:LAN_ENTRY_SPLASH_SUPPRESSIONS)
      LAN_ENTRY_SPLASH_SUPPRESSIONS = [
        :INTIMIDATE, :ESPANTO, :ILLUMINATE
      ].freeze
    end

    unless const_defined?(:LAN_FUGITIVE_TEXT_FRAGMENTS)
      LAN_FUGITIVE_TEXT_FRAGMENTS = [
        "outros pokemon tambem ganharam pontos de experiencia",
        "outros pokémon também ganharam pontos de experiência",
        "otros pokemon tambien ganaron puntos de experiencia",
        "otros pokémon también ganaron puntos de experiencia"
      ].freeze
    end

    module_function

    def online_battle_scene_sync?(battle = nil)
      ctx = active_context rescue nil
      return false unless ctx && AnilLanRework.connected?
      return true if battle.nil? || !ctx.respond_to?(:battle) || ctx.battle.nil?
      ctx.battle.equal?(battle)
    rescue
      false
    end

    def suppress_passive_ability_text?(battle, ability)
      return false unless online_battle_scene_sync?(battle)
      LAN_PASSIVE_ABILITY_TEXT_SUPPRESSIONS.include?(ability.to_sym)
    rescue
      false
    end

    def suppress_entry_ability_splash?(battle, ability)
      return false unless online_battle_scene_sync?(battle)
      LAN_ENTRY_SPLASH_SUPPRESSIONS.include?(ability.to_sym)
    rescue
      false
    end

    def text_lead_limit(ctx = nil)
      ctx ||= active_context rescue nil
      return LAN_BATTLE_TEXT_LEAD_LIMIT.to_i unless ctx
      return 0 if [:pvp, :coop].include?(ctx.mode)
      LAN_BATTLE_TEXT_LEAD_LIMIT.to_i
    rescue
      LAN_BATTLE_TEXT_LEAD_LIMIT.to_i
    end

    def send_party_sync(to_id = nil)
      return unless defined?(AnilLanRework::TradeSync)
      AnilLanRework::TradeSync.send_party_sync(to_id)
    rescue => e
      AnilLanRework.log("battle sync send_party_sync forward error #{e.class}: #{e.message}")
    end
  end
end

if defined?(Battle::AbilityEffects)
  Battle::AbilityEffects::AfterMoveUseFromTarget.add(:OVERGROW,
    proc { |ability, target, user, move, switched_battlers, battle|
      next if !target.droppedBelowThirdHP
      if AnilLanRework::BattleSync.suppress_passive_ability_text?(battle, ability)
        AnilLanRework.log("lan passive ability text suppressed battle_id=#{AnilLanRework::BattleSync.active_context&.battle_id} ability=#{ability} battler=#{target.index}")
        next
      end
      battle.pbShowAbilitySplash(target)
      type = GameData::Ability.get(ability).flags[0] if !GameData::Ability.get(ability).flags.empty?
      type = GameData::Type.get(type).name if type && GameData::Type.exists?(type)
      if type
        battle.pbDisplay(_INTL("¡{1} activado! Los ataques de tipo {2} de {3} ahora son más potentes.", target.abilityName, type, target.pbThis(true)))
      else
        battle.pbDisplay(_INTL("¡{1} activado! Los ataques del primer tipo de {2} ahora son más potentes.", target.abilityName, target.pbThis(true)))
      end
      battle.pbHideAbilitySplash(target)
    }
  )
  Battle::AbilityEffects::AfterMoveUseFromTarget.copy(:OVERGROW, :TORRENT, :BLAZE, :SWARM, :SOBRECARGA)

  Battle::AbilityEffects::OnSwitchIn.add(:OVERGROW,
    proc { |ability, battler, battle, switch_in|
      next if battler.hp > (battler.totalhp / 3).floor
      if AnilLanRework::BattleSync.suppress_passive_ability_text?(battle, ability)
        AnilLanRework.log("lan switch-in ability text suppressed battle_id=#{AnilLanRework::BattleSync.active_context&.battle_id} ability=#{ability} battler=#{battler.index}")
        next
      end
      battle.pbShowAbilitySplash(battler)
      type = GameData::Ability.get(ability).flags[0] if !GameData::Ability.get(ability).flags.empty?
      type = GameData::Type.get(type).name if type && GameData::Type.exists?(type)
      if type
        battle.pbDisplay(_INTL("¡{1} activado! Los ataques de tipo {2} de {3} ahora son más potentes.", battler.abilityName, type, battler.pbThis(true)))
      else
        battle.pbDisplay(_INTL("¡{1} activado! Los ataques del primer tipo de {2} ahora son más potentes.", battler.abilityName, battler.pbThis(true)))
      end
      battle.pbHideAbilitySplash(battler)
    }
  )
  Battle::AbilityEffects::OnSwitchIn.copy(:OVERGROW, :TORRENT, :BLAZE, :SWARM, :SOBRECARGA)

  Battle::AbilityEffects::OnSwitchIn.add(:INTIMIDATE,
    proc { |ability, battler, battle, switch_in|
      next if battler.effects[PBEffects::OneUseAbility] == ability
      show_splash = !AnilLanRework::BattleSync.suppress_entry_ability_splash?(battle, ability)
      battle.pbShowAbilitySplash(battler) if show_splash
      battle.allOtherSideBattlers(battler.index).each do |b|
        next if !b.near?(battler)
        check_item = true
        if b.hasActiveAbility?([:CONTRARY, :GUARDDOG])
          check_item = false if b.statStageAtMax?(:ATTACK)
        elsif b.statStageAtMin?(:ATTACK)
          check_item = false
        end
        check_ability = b.pbLowerAttackStatStageIntimidate(battler)
        b.pbAbilitiesOnIntimidated if check_ability
        b.pbItemOnIntimidatedCheck if check_item
      end
      battle.pbHideAbilitySplash(battler) if show_splash
      battler.effects[PBEffects::OneUseAbility] = ability
    }
  )

  Battle::AbilityEffects::OnSwitchIn.add(:ESPANTO,
    proc { |ability, battler, battle, switch_in|
      next if battler.effects[PBEffects::OneUseAbility] == ability
      show_splash = !AnilLanRework::BattleSync.suppress_entry_ability_splash?(battle, ability)
      battle.pbShowAbilitySplash(battler) if show_splash
      battle.allOtherSideBattlers(battler.index).each do |b|
        next if !b.near?(battler)
        check_item = true
        if b.hasActiveAbility?([:CONTRARY])
          check_item = false if b.statStageAtMax?(:SPECIAL_ATTACK)
        elsif b.statStageAtMin?(:SPECIAL_ATTACK)
          check_item = false
        end
        check_ability = b.pbLowerSpecialAttackStatStageIntimidate(battler)
        b.pbAbilitiesOnIntimidated if check_ability
        b.pbItemOnIntimidatedCheck if check_item
      end
      battle.pbHideAbilitySplash(battler) if show_splash
      battler.effects[PBEffects::OneUseAbility] = ability
    }
  )

  Battle::AbilityEffects::OnSwitchIn.add(:ILLUMINATE,
    proc { |ability, battler, battle, switch_in|
      next if battler.effects[PBEffects::OneUseAbility] == ability
      show_splash = !AnilLanRework::BattleSync.suppress_entry_ability_splash?(battle, ability)
      battle.pbShowAbilitySplash(battler) if show_splash
      battle.allOtherSideBattlers(battler.index).each do |b|
        next if !b.near?(battler)
        b.pbLowerStatStageByAbility(:ACCURACY, 1, battler, false)
      end
      battle.pbHideAbilitySplash(battler) if show_splash
      battler.effects[PBEffects::OneUseAbility] = ability
    }
  )
end

module AnilLanRework
  PLAYER_CFG = "multiplayer_player.txt"
  IP_CFG     = "multiplayer_ip.txt"
  COOP_PARTIAL_CFG_KEY = "coop_partial"
  COOP_TOTAL_CFG_KEY   = "coop_total"

  def self.read_cfg(file, key, default = "")
    if File.exist?(file)
      File.readlines(file, encoding: "UTF-8").each do |line|
        parts = line.strip.split("=", 2)
        return parts[1].to_s.strip if parts.size == 2 && parts[0].strip == key
      end
    end
    default
  end

  def self.write_cfg(file, key, value)
    rows = {}
    if File.exist?(file)
      File.readlines(file, encoding: "UTF-8").each do |line|
        parts = line.strip.split("=", 2)
        rows[parts[0].strip] = parts[1].to_s.strip if parts.size == 2
      end
    end
    rows[key] = value.to_s
    File.open(file, "w:UTF-8") do |f|
      rows.each { |k, v| f.puts("#{k}=#{v}") }
    end
  end

  def self.cfg_true?(file, key, default = false)
    value = read_cfg(file, key, default ? "1" : "0").to_s.strip.downcase
    return true if ["1", "true", "on", "yes", "sim"].include?(value)
    return false if ["0", "false", "off", "no", "nao"].include?(value)
    default
  end

  def self.coop_partial_enabled?
    cfg_true?(PLAYER_CFG, COOP_PARTIAL_CFG_KEY, true)
  end

  def self.coop_total_enabled?
    cfg_true?(PLAYER_CFG, COOP_TOTAL_CFG_KEY, false)
  end

  def self.set_coop_partial_enabled(enabled)
    enabled = enabled ? true : false
    write_cfg(PLAYER_CFG, COOP_PARTIAL_CFG_KEY, enabled ? "1" : "0")
    write_cfg(PLAYER_CFG, COOP_TOTAL_CFG_KEY, "0") if enabled
  end

  def self.set_online_level_cap_state(active)
    return unless defined?($player) && $player
    $player.connecting_online = (active ? true : false) if $player.respond_to?(:connecting_online=)
  rescue
  end

  def self.set_coop_total_enabled(enabled)
    enabled = enabled ? true : false
    write_cfg(PLAYER_CFG, COOP_TOTAL_CFG_KEY, enabled ? "1" : "0")
    write_cfg(PLAYER_CFG, COOP_PARTIAL_CFG_KEY, "0") if enabled
  end
end

module System
  def self.uptime
    Time.now.to_f
  end
end unless defined?(System) && System.respond_to?(:uptime)

def lerp(a, b, duration, start_time, current_time = nil)
  return b.to_f if duration <= 0
  delta = current_time ? (current_time.to_f - start_time.to_f) : start_time.to_f
  return a.to_f if delta <= 0
  return b.to_f if delta >= duration
  a + (b - a) * (delta / duration.to_f)
end

module AnilLanRework
  VERSION            = "draft-2026-04-11"
  SERVER_PORT        = 7654
  DISCOVERY_PORT     = 7655
  PLAYER_SEND_TICK   = 2
  MULTIPLAYER_DOUBLE_WILD_CHANCE = 5 unless const_defined?(:MULTIPLAYER_DOUBLE_WILD_CHANCE)

  # Pasta de skins para sprites de caminhada (walk sprites)
  SKINS_FOLDER = "Graphics/Skins/" unless const_defined?(:SKINS_FOLDER)

  def self.normalize_graphic_name(name, folder = nil)
    value = name.to_s.strip
    return "" if value.empty?
    prefix = folder.to_s
    value = value.sub(/\A#{Regexp.escape(prefix)}/i, "") unless prefix.empty?
    value
  rescue
    name.to_s.strip
  end

  def self.native_trainer_type_for_character(char_name)
    target = normalize_graphic_name(char_name, "Graphics/Characters/")
    return nil if target.empty?
    GameData::TrainerType.each do |trainer_type|
      begin
        charset_name = normalize_graphic_name(
          GameData::TrainerType.charset_filename_brief(trainer_type.id),
          "Graphics/Characters/"
        )
        return trainer_type.id if !charset_name.empty? && charset_name.casecmp(target).zero?
      rescue
      end
      begin
        front_name = normalize_graphic_name(
          GameData::TrainerType.front_sprite_filename(trainer_type.id),
          "Graphics/Trainers/"
        )
        return trainer_type.id if !front_name.empty? && front_name.casecmp(target).zero?
      rescue
      end
    end
    nil
  rescue
    nil
  end

  def self.player_metadata_for_character(char_name)
    target = normalize_graphic_name(char_name, "Graphics/Characters/")
    return nil if target.empty?
    GameData::PlayerMetadata.each do |meta|
      return meta if meta.walk_charset.to_s.casecmp(target).zero?
    end
    nil
  rescue
    nil
  end

  def self.trainer_type_for_character(char_name, fallback = nil)
    meta = player_metadata_for_character(char_name)
    trainer_type = meta&.trainer_type
    return trainer_type if trainer_type
    native_type = native_trainer_type_for_character(char_name)
    return native_type if native_type
    return fallback if fallback
    GameData::TrainerType.keys.first
  rescue
    fallback || (GameData::TrainerType.keys.first rescue nil)
  end

  def self.charset_name_for_trainer_type(trainer_type)
    normalize_graphic_name(GameData::TrainerType.charset_filename_brief(trainer_type), "Graphics/Characters/")
  rescue
    ""
  end

  def self.trainer_sprite_name_for_character(char_name, back = false)
    trainer_type = trainer_type_for_character(char_name, nil)
    if trainer_type
      sprite = if back
                 GameData::TrainerType.back_sprite_filename(trainer_type).to_s
               else
                 GameData::TrainerType.front_sprite_filename(trainer_type).to_s
               end
      sprite = normalize_graphic_name(sprite, "Graphics/Trainers/")
      return sprite unless sprite.empty?
    end
    direct = normalize_graphic_name(char_name)
    if back
      direct_back = direct + "_back"
      return direct_back if !direct.empty? && (pbResolveBitmap("Graphics/Trainers/" + direct_back) rescue nil)
    else
      return direct if !direct.empty? && (pbResolveBitmap("Graphics/Trainers/" + direct) rescue nil)
    end
    ""
  rescue
    ""
  end

  # Carrega dinamicamente as skins da pasta
  def self.available_characters
    chars = []
    seen = {}
    GameData::PlayerMetadata.each do |meta|
      char_name = meta.walk_charset.to_s.strip
      next if char_name.empty?
      key = char_name.downcase
      next if seen[key]
      trainer_type = meta.trainer_type
      label = ""
      begin
        label = GameData::TrainerType.get(trainer_type).real_name.to_s
      rescue
        label = ""
      end
      label = char_name if label.empty?
      label = label.gsub('POKEMONTRAINER_', '').gsub('_', ' ')
      chars << {
        "label"          => label,
        "char_name"      => char_name,
        "trainer_sprite" => trainer_sprite_name_for_character(char_name),
        "player_meta_id" => meta.id
      }
      seen[key] = true
    end
    GameData::TrainerType.each do |trainer_type|
      char_name = charset_name_for_trainer_type(trainer_type.id)
      next if char_name.empty?
      key = char_name.downcase
      next if seen[key]
      label = trainer_type.real_name.to_s
      label = trainer_type.id.to_s if label.empty?
      chars << {
        "label"          => label,
        "char_name"      => char_name,
        "trainer_sprite" => trainer_sprite_name_for_character(char_name),
        "player_meta_id" => nil,
        "trainer_type"   => trainer_type.id
      }
      seen[key] = true
    end
    if File.directory?(SKINS_FOLDER)
      Dir.entries(SKINS_FOLDER).each do |f|
        next unless f.downcase.end_with?('.png')
        skin_name = File.basename(f, '.*')
        key = skin_name.downcase
        next if seen[key]
        display_name = skin_name.gsub('POKEMONTRAINER_', '').gsub('_', ' ')
        chars << {
          "label"          => display_name,
          "char_name"      => skin_name,
          "trainer_sprite" => trainer_sprite_name_for_character(skin_name),
          "player_meta_id" => nil,
          "trainer_type"   => trainer_type_for_character(skin_name, nil)
        }
        seen[key] = true
      end
    end
    if chars.empty?
      chars = [{
        "label"          => "Treinador Padrao",
        "char_name"      => "POKEMONTRAINER_RojoNeutro",
        "trainer_sprite" => trainer_sprite_name_for_character("POKEMONTRAINER_RojoNeutro"),
        "player_meta_id" => nil,
        "trainer_type"   => trainer_type_for_character("POKEMONTRAINER_RojoNeutro", nil)
      }]
    end
    return chars.sort_by { |c| c["label"].to_s }
  end
  SNAPSHOT_SEND_TICK = 40
  EVENT_STREAM_TICK  = 3
  PARTY_SEND_TICK    = 600
  KEEPALIVE_TICK     = 180
  PACKET_TRACE       = false
  JOIN_TIMEOUT       = 20.0
  BATTLE_INVITE_TIMEOUT = 20.0
  TURN_TIMEOUT       = 10.0
  DISCOVERY_TIMEOUT  = 5.5
  DISCOVERY_MAGIC    = "ANIL_LAN_REWORK_DISCOVERY_V1"
  FOLLOW_HOST_CAMERA = false
  LAN_BRIEF_MESSAGE_PAUSE  = 1
  LAN_MESSAGE_PAUSE        = 1
  LAN_PAUSED_MESSAGE_PAUSE = 1
  LAN_BATTLE_TEXT_LEAD_LIMIT = 1
  LAN_BATTLE_TEXT_SYNC_TIMEOUT = 5.0
  REMOTE_SPAWN_AUTHORITY_DISTANCE = 12
  REMOTE_SUBPIXELS_X = (Game_Map::REAL_RES_X rescue 128)
  REMOTE_SUBPIXELS_Y = (Game_Map::REAL_RES_Y rescue 128)
  REMOTE_INTERP_SPEED_X = (REMOTE_SUBPIXELS_X * 10 / 32).clamp(12, REMOTE_SUBPIXELS_X)
  REMOTE_INTERP_SPEED_Y = (REMOTE_SUBPIXELS_Y * 10 / 32).clamp(12, REMOTE_SUBPIXELS_Y)
  REMOTE_TELEPORT_THRESHOLD_TILES = 6
  REMOTE_BUSY_BALLOON_COOLDOWN = 1.5
  REMOTE_STATUS_TONES = {
    :SLEEP    => Tone.new(-40, -40, 70, 10),
    :POISON   => Tone.new(70, -20, 70, 0),
    :BURN     => Tone.new(90, -35, -35, 0),
    :PARALYSIS => Tone.new(85, 85, -40, 0),
    :FROZEN   => Tone.new(-30, 40, 100, 0)
  }.freeze unless const_defined?(:REMOTE_STATUS_TONES)

  @connection       = nil
  @players          = {}
  @self_internal_id = nil
  @self_display_id  = nil
  @self_name        = nil
  @is_host          = false
  @enabled          = false
  @last_error_message = nil
  @map_refresh_requested = 0
  @delayed_map_refresh_at = nil
  @delayed_map_refresh_reason = nil
  @delayed_map_refresh_passes = 0
  @pre_coop_location = nil
  @peer_interaction_cooldown_until = 0
  @pending_return_location = nil
  @pending_same_map_transfer = nil

  class << self
    attr_accessor :connection
    attr_accessor :players
    attr_accessor :self_internal_id
    attr_accessor :self_display_id
    attr_accessor :self_name
    attr_accessor :is_host
    attr_accessor :enabled
    attr_accessor :last_error_message
    attr_accessor :map_refresh_requested
    attr_accessor :delayed_map_refresh_at
    attr_accessor :delayed_map_refresh_reason
    attr_accessor :delayed_map_refresh_passes
    attr_accessor :pre_coop_location
    attr_accessor :peer_interaction_cooldown_until
    attr_accessor :pending_return_location
    attr_accessor :pending_same_map_transfer
  end

  module_function

  def safe_ui_text(value)
    str = value.to_s.dup
    begin
      return str.encode(Encoding::UTF_8, invalid: :replace, undef: :replace, replace: "?")
    rescue
    end
    begin
      win1252 = Encoding.find("Windows-1252")
      return str.dup.force_encoding(win1252).encode(Encoding::UTF_8, invalid: :replace, undef: :replace, replace: "?")
    rescue
    end
    str.force_encoding(Encoding::UTF_8) rescue nil
    return str
  end

  def ui_format(template, *args)
    text = safe_ui_text(template)
    args.each_with_index do |value, idx|
      text = text.gsub("{#{idx + 1}}", safe_ui_text(value))
    end
    return text
  rescue
    return template.to_s
  end

  def mark_skip_battle_evolution_once(mode = nil)
    return unless defined?($game_temp) && $game_temp
    $game_temp.instance_variable_set(:@anil_skip_battle_evolution_once, true)
    $game_temp.instance_variable_set(:@anil_skip_battle_evolution_mode, mode.to_sym) if mode
  rescue
  end

  def skip_battle_evolution_once?
    return false unless defined?($game_temp) && $game_temp
    !!$game_temp.instance_variable_get(:@anil_skip_battle_evolution_once)
  rescue
    false
  end

  def skip_battle_evolution_mode
    return nil unless defined?($game_temp) && $game_temp
    mode = $game_temp.instance_variable_get(:@anil_skip_battle_evolution_mode)
    mode ? mode.to_sym : nil
  rescue
    nil
  end

  def clear_skip_battle_evolution_once
    return unless defined?($game_temp) && $game_temp
    $game_temp.instance_variable_set(:@anil_skip_battle_evolution_once, false)
    $game_temp.instance_variable_set(:@anil_skip_battle_evolution_mode, nil)
  rescue
  end

  def log(text)
    File.open("multiplayer_debug.txt", "a") do |f|
      f.puts("[#{Time.now.strftime("%H:%M:%S")}] #{text}")
    end
  rescue
  end

  def packet_trace?
    PACKET_TRACE == true
  end

  def packet_log_summary(packet)
    return packet.inspect unless packet.is_a?(Hash)
    filtered = packet.reject { |k, _| k == "events" }
    if packet["events"].is_a?(Hash)
      filtered = filtered.merge("events_count" => packet["events"].length)
    end
    filtered.inspect
  end

  def trace_packet(prefix, packet)
    return unless packet_trace?
    log("#{prefix} #{packet_log_summary(packet)}")
  rescue
  end

  def sanitize_id(text, fallback = "jogador")
    cleaned = text.to_s.downcase.gsub(/[^a-z0-9]+/, "-").gsub(/\A-+|-+\z/, "")
    cleaned = fallback if cleaned.empty?
    cleaned[0, 40]
  end

  def machine_token
    raw = begin
      Socket.gethostname
    rescue
      ENV["COMPUTERNAME"] || ENV["HOSTNAME"] || "pc"
    end
    sanitize_id(raw, "pc")
  end

  def resolve_internal_id(config_id)
    "#{sanitize_id(config_id)}-#{machine_token}"
  end

  def private_ipv4?(ip)
    octets = ip.to_s.split(".").map { |v| v.to_i }
    return false unless octets.length == 4 && octets.all? { |v| v.between?(0, 255) }
    return false if octets[0] == 0 || octets[0] == 127
    return true if octets[0] == 10
    return true if octets[0] == 192 && octets[1] == 168
    return true if octets[0] == 172 && octets[1].between?(16, 31)
    return true if octets[0] == 169 && octets[1] == 254
    false
  end

  def local_ipv4_candidates
    candidates = Socket.ip_address_list.map do |addr|
      next unless addr.ipv4?
      ip = addr.ip_address.to_s
      next unless private_ipv4?(ip)
      ip
    end.compact.uniq
    
    # Prioritiza VPNs (ZeroTier, Radmin, Hamachi)
    candidates.sort_by do |ip|
      type = detect_network_type(ip)
      case type
      when "ZeroTier", "Radmin", "Hamachi" then 0
      when "Wi-Fi/LAN" then 1
      else 2
      end
    end
  rescue
    []
  end

  def local_ip_summary
    ips = local_ipv4_candidates
    return "127.0.0.1" if ips.empty?
    ips.map { |ip| "#{ip} [#{detect_network_type(ip)}]" }.join(", ")
  end

  def discovery_broadcast_targets
    targets = ["255.255.255.255"]
    local_ipv4_candidates.each do |ip|
      parts = ip.split(".")
      next unless parts.length == 4
      
      # Broadcast padrão /24 (Wi-Fi de casa)
      targets << "#{parts[0]}.#{parts[1]}.#{parts[2]}.255"
      
      # Broadcast /16 (Usado pelo ZeroTier, Hamachi, Radmin)
      targets << "#{parts[0]}.#{parts[1]}.255.255"
      
      # Broadcast /8 (Garante que acha em redes virtuais maiores)
      targets << "#{parts[0]}.255.255.255"
    end
    targets.uniq
  end

  def discover_hosts(timeout = DISCOVERY_TIMEOUT)
    socket = UDPSocket.new
    socket.setsockopt(Socket::SOL_SOCKET, Socket::SO_BROADCAST, true) rescue nil
    socket.bind("0.0.0.0", 0)

    packet = { "type" => "discover_host", "magic" => DISCOVERY_MAGIC, "display_id" => @self_display_id.to_s }
    payload = AnilLanPureJSON.encode(packet)
    
    discovery_broadcast_targets.each do |target|
      socket.send(payload, 0, target, DISCOVERY_PORT) rescue nil
    end

    hosts = {}
    deadline = Time.now.to_f + timeout.to_f
    while (remaining = deadline - Time.now.to_f) > 0
      ready = IO.select([socket], nil, nil, remaining)
      break unless ready
      data, addr = socket.recvfrom(4096)
      msg = AnilLanPureJSON.decode(data.to_s)
      next unless msg.is_a?(Hash) && msg["type"] == "discover_ack" && msg["magic"] == DISCOVERY_MAGIC
      ip = msg["ip"].to_s.empty? ? addr[3].to_s : msg["ip"].to_s
      
      hosts[ip] = {
        "ip"            => ip,
        "host_id"       => msg["host_id"].to_s,
        "host_name"     => msg["host_name"].to_s
      }
    end
    hosts.values
  ensure
    socket.close rescue nil if socket
  end

  def pick_discovered_host(hosts, preferred_ip = nil)
    return nil if hosts.nil? || hosts.empty?
    preferred = preferred_ip.to_s.strip
    if !preferred.empty?
      match = hosts.find { |entry| entry["ip"].to_s == preferred }
      return match if match
    end
    hosts.first
  end

  def detect_network_type(ip)
    octets = ip.to_s.split(".").map { |v| v.to_i }
    return "LAN" if octets.empty?
    return "ZeroTier" if octets[0] == 172 && (octets[1] >= 20 && octets[1] <= 31)
    return "Radmin" if octets[0] == 26
    return "Hamachi" if octets[0] == 25
    return "ZeroTier/VPN" if octets[0] == 10
    return "Wi-Fi/LAN" if octets[0] == 192 && octets[1] == 168
    return "VPN/LAN"
  end

  def discovered_host_label(entry)
    return "" unless entry.is_a?(Hash)
    name = entry["host_name"].to_s.strip
    ip   = entry["ip"].to_s.strip
    net_type = detect_network_type(ip)
    return "#{name} [#{net_type}]" if ip.empty?
    return "#{ip} [#{net_type}]" if name.empty?
    ui_format("{1} ({2}) [{3}]", name, ip, net_type)
  end

  def connected?
    !!(@connection && @connection.connected?)
  end

  def enabled?
    @enabled == true
  end

  def host?
    @is_host == true
  end

  def reset_runtime_state
    @players = {}
  end

  def activate_runtime!(player_id:, player_name:, is_host:)
    @self_display_id = player_id.to_s
    @self_internal_id = resolve_internal_id(player_id)
    @self_name = player_name.to_s
    @is_host = is_host ? true : false
    @enabled = true
    AnilLanRework.set_online_level_cap_state(true)
    @last_error_message = nil
    @players = {}
  end

  def deactivate_runtime!
    was_client = (@enabled == true && @is_host == false)
    @enabled = false
    @is_host = false
    AnilLanRework.set_online_level_cap_state(false)
    clear_delayed_map_refresh!
    @pending_same_map_transfer = nil
    reset_runtime_state
    WorldSync.authoritative_map_id = nil if defined?(WorldSync)
    WorldSync.host_reported_map_id = nil if defined?(WorldSync)
    WorldSync.host_reported_map_frame = -1 if defined?(WorldSync)
    WorldSync.pending_snapshot = nil if defined?(WorldSync)
    BattleSync.clear_context if defined?(BattleSync)

    if was_client && @pre_coop_location
      loc = @pre_coop_location
      @pre_coop_location = nil
      log("RESTORING pre-coop location: #{loc.inspect}")
      @pending_return_location = loc
      apply_pending_return_location!
    else
      @pending_return_location = nil
    end
  end

  def apply_pending_return_location!(scene = nil)
    loc = @pending_return_location
    return false unless loc.is_a?(Hash)
    scene ||= $scene
    return false unless scene.is_a?(Scene_Map)
    return false unless $game_temp && $game_map && $game_player
    return false if $game_temp.in_battle
    return false if $game_temp.message_window_showing
    return false if (pbMapInterpreterRunning? rescue false)
    begin
      $game_temp.player_new_map_id      = loc[:map_id]
      $game_temp.player_new_x           = loc[:x]
      $game_temp.player_new_y           = loc[:y]
      $game_temp.player_new_direction   = loc[:dir]
      $game_temp.player_transferring    = true
      $game_temp.transition_processing  = true
      pbDismountBike rescue nil
      scene.transfer_player
      request_map_graphics_refresh!("disconnect_restore", 4)
      @pending_return_location = nil
      true
    rescue => e
      log("apply_pending_return_location error #{e.class}: #{e.message}")
      false
    end
  end

  def request_same_map_transfer!(reason = nil, passes = 4)
    return false unless $game_map && $game_player
    @pending_same_map_transfer = {
      :map_id  => $game_map.map_id,
      :x       => $game_player.x,
      :y       => $game_player.y,
      :dir     => $game_player.direction,
      :reason  => reason.to_s,
      :passes  => [passes.to_i, 1].max
    }
    log("same_map_transfer requested reason=#{reason}") if reason
    true
  rescue => e
    log("request_same_map_transfer error #{e.class}: #{e.message}")
    false
  end

  def apply_pending_same_map_transfer!(scene = nil)
    loc = @pending_same_map_transfer
    return false unless loc.is_a?(Hash)
    scene ||= $scene
    return false unless scene.is_a?(Scene_Map)
    return false unless $game_temp && $game_map && $game_player
    return false if $game_temp.in_battle
    return false if $game_temp.message_window_showing
    return false if (pbMapInterpreterRunning? rescue false)
    begin
      $game_temp.player_new_map_id      = loc[:map_id]
      $game_temp.player_new_x           = loc[:x]
      $game_temp.player_new_y           = loc[:y]
      $game_temp.player_new_direction   = loc[:dir]
      $game_temp.player_transferring    = true
      $game_temp.transition_processing  = true
      pbDismountBike rescue nil
      scene.transfer_player
      request_map_graphics_refresh!(loc[:reason], loc[:passes])
      schedule_delayed_map_refresh!("#{loc[:reason]}_settle", 0.75, loc[:passes])
      @pending_same_map_transfer = nil
      true
    rescue => e
      log("apply_pending_same_map_transfer error #{e.class}: #{e.message}")
      false
    end
  end

  def connect(ip, player_id, player_name, char_name, is_host = false)
    activate_runtime!(player_id: player_id, player_name: player_name, is_host: is_host)
    @connection = AnilLanRework::Connection.new
    timeout_window = if $joiplay
                      [JOIN_TIMEOUT.to_f + 15.0, 40.0].max
                     else
                      [JOIN_TIMEOUT.to_f + 10.0, 30.0].max
                     end
    ok = false
    worker_error = nil
    worker = Thread.new do
      begin
        ok = @connection.connect(ip,
          internal_id: @self_internal_id,
          display_id: @self_display_id,
          player_name: @self_name,
          char_name: char_name,
          is_host: @is_host
        )
      rescue => e
        worker_error = e
      end
    end
    finished = worker.join(timeout_window)
    unless finished
      @last_error_message = "connection timeout"
      @connection.disconnect rescue nil
      worker.kill rescue nil
      disconnect
      return false
    end
    raise worker_error if worker_error
    unless ok
      @last_error_message = @connection&.last_error.to_s
      disconnect
    end
    if ok
      if defined?(WorldSync)
        WorldSync.send_player_state
        @connection.flush_batch rescue nil
      end
      TradeSync.send_party_sync if defined?(TradeSync)
    end
    ok
  rescue => e
    @last_error_message = e.message
    disconnect
    false
  end

  def disconnect
    @connection&.disconnect
    @connection = nil
    deactivate_runtime!
  end

  def request_map_graphics_refresh!(reason = nil, passes = 2)
    passes = [passes.to_i, 1].max
    current = @map_refresh_requested.to_i
    @map_refresh_requested = [current, passes].max
    log("map refresh requested reason=#{reason}") if reason
  end

  def schedule_delayed_map_refresh!(reason = nil, delay_seconds = 5.0, passes = 2)
    delay = [delay_seconds.to_f, 0.0].max
    @delayed_map_refresh_at = Time.now.to_f + delay
    @delayed_map_refresh_reason = reason.to_s
    @delayed_map_refresh_passes = [passes.to_i, 1].max
    log("delayed map refresh scheduled reason=#{reason} delay=#{delay} passes=#{@delayed_map_refresh_passes}")
  end

  def clear_delayed_map_refresh!
    @delayed_map_refresh_at = nil
    @delayed_map_refresh_reason = nil
    @delayed_map_refresh_passes = 0
  end

  def process_delayed_map_refresh!(scene = nil)
    scheduled_at = @delayed_map_refresh_at
    return false unless scheduled_at
    return false if Time.now.to_f < scheduled_at.to_f
    scene ||= $scene
    return false unless scene.is_a?(Scene_Map)
    return false unless $game_temp && $game_map && $game_player
    return false if $game_temp.in_battle
    return false if $game_temp.message_window_showing
    return false if (pbMapInterpreterRunning? rescue false)
    passes = [@delayed_map_refresh_passes.to_i, 1].max
    reason = @delayed_map_refresh_reason
    clear_delayed_map_refresh!
    request_map_graphics_refresh!(reason, passes)
    true
  end

  def suppress_peer_interaction!(frames = 12)
    current_frame = Graphics.frame_count rescue 0
    frames = [frames.to_i, 1].max
    @peer_interaction_cooldown_until = [@peer_interaction_cooldown_until.to_i, current_frame + frames].max
  end

  def peer_interaction_suppressed?
    current_frame = Graphics.frame_count rescue 0
    current_frame < @peer_interaction_cooldown_until.to_i
  end

  def clear_input_buffer
    2.times do
      Input.update rescue nil
      Graphics.update rescue nil
    end
  end

  def clear_map_graphics_refresh!
    @map_refresh_requested = 0
  end

  def fade_to_black_and_freeze
    Graphics.freeze rescue nil
  rescue
  end

  def rebuild_scene_map!(reason = nil, passes = 3)
    request_map_graphics_refresh!(reason, passes)
    Graphics.frame_reset rescue nil
    $scene = Scene_Map.new
  rescue => e
    log("rebuild_scene_map error #{e.class}: #{e.message}")
    $scene = Scene_Map.new
  end

  def hard_refresh_screen!(reason = nil, passes = 5)
    log("hard_refresh_screen triggered reason=#{reason}")
    pbFadeOutIn do
      $game_map&.setup($game_map.map_id)
      $game_player&.moveto($game_player.x, $game_player.y)
      $game_player&.straighten
      $scene = Scene_Map.new
    end
    true
  end

  def consume_map_graphics_refresh?
    count = @map_refresh_requested.to_i
    return false if count <= 0
    @map_refresh_requested = count - 1
    true
  end

  def refresh_scene_map_graphics!(scene = nil)
    scene ||= $scene
    return false unless scene.is_a?(Scene_Map)
    begin
      $game_map.need_refresh = true if $game_map
      if scene.respond_to?(:disposeSpritesets) && scene.respond_to?(:createSpritesets)
        scene.disposeSpritesets
        # RPG::Cache.clear removido para evitar bugs no Joiplay
        scene.createSpritesets
        scene.updateSpritesets(true) if scene.respond_to?(:updateSpritesets)
      end
      Graphics.frame_reset rescue nil
      Graphics.update rescue nil
      log("map graphics refreshed map_id=#{$game_map&.map_id}")
      true
    rescue => e
      log("map graphics refresh error #{e.class}: #{e.message}")
      false
    end
  end

  def update_player_config
    file = "multiplayer_player.txt"
    return unless defined?($player) && $player
    name = $player.name.to_s
    clean_name = name.gsub(/[^a-zA-Z0-9]/, '')
    id = "jogador-#{clean_name}"
    char = $game_player.character_name.to_s rescue "trainer_m"

    rows = {}
    if File.exist?(file)
      File.readlines(file, encoding: "UTF-8").each do |line|
        parts = line.strip.split("=", 2)
        rows[parts[0].strip] = parts[1].to_s.strip if parts.size == 2
      end
    end
    rows["id"] = id
    rows["nome"] = name
    rows["char"] = char
    rows[COOP_PARTIAL_CFG_KEY] = "1" unless rows.key?(COOP_PARTIAL_CFG_KEY)
    rows[COOP_TOTAL_CFG_KEY] = "0" unless rows.key?(COOP_TOTAL_CFG_KEY)

    File.open(file, "wb") do |f|
      f.write(rows.map { |k, v| "#{k}=#{v}\n" }.join.encode(Encoding::UTF_8))
    end
    log("player config updated: #{id}")
  rescue => e
    log("update_player_config error: #{e}")
  end
end

module AnilLanRework
  module RememberedSessions
    FILE_PATH   = "multiplayer_sessions_rework.json"
    MAX_ENTRIES = 24

    module_function

    def load_entries
      return [] unless File.exist?(FILE_PATH)
      data = AnilLanPureJSON.decode(File.binread(FILE_PATH))
      return [] unless data.is_a?(Array)
      entries = data.map { |entry| normalize_entry(entry) }.compact
      entries.sort_by { |entry| -entry["last_seen_at"].to_i }
    rescue => e
      AnilLanRework.log("remembered sessions load error #{e.class}: #{e.message}")
      []
    end

    def save_entries(entries)
      rows = Array(entries).map { |entry| normalize_entry(entry) }.compact
      File.open(FILE_PATH, "wb") do |f|
        f.write(AnilLanPureJSON.encode(rows.first(MAX_ENTRIES)).encode(Encoding::UTF_8))
      end
    rescue => e
      AnilLanRework.log("remembered sessions save error #{e.class}: #{e.message}")
    end

    def normalize_entry(entry)
      return nil unless entry.is_a?(Hash)
      host_id = entry["host_id"].to_s.strip
      ip      = entry["last_ip"].to_s.strip
      return nil if host_id.empty? || ip.empty?
      {
        "host_id"       => host_id,
        "host_name"     => entry["host_name"].to_s,
        "display_id"    => entry["display_id"].to_s,
        "last_ip"       => ip,
        "last_seen_at"  => entry["last_seen_at"].to_i,
        "session_token" => entry["session_token"].to_s
      }
    rescue
      nil
    end

    def remember_session(ip, host_id:, host_name:, display_id: "", session_token: "")
      entry = normalize_entry(
        "host_id"       => host_id,
        "host_name"     => host_name,
        "display_id"    => display_id,
        "last_ip"       => ip,
        "last_seen_at"  => Time.now.to_i,
        "session_token" => session_token
      )
      return nil unless entry
      rows = load_entries.reject { |row| row["host_id"].to_s == entry["host_id"].to_s }
      rows.unshift(entry)
      save_entries(rows)
      entry
    end

    def forget_session(host_id)
      key = host_id.to_s
      rows = load_entries.reject { |entry| entry["host_id"].to_s == key }
      save_entries(rows)
    end

    def host_label(entry)
      row = normalize_entry(entry)
      return "" unless row
      name = row["host_name"].to_s
      name = row["display_id"].to_s if name.empty?
      name = row["host_id"].to_s if name.empty?
      "#{name} (#{row['last_ip']})"
    end

    def request(ip, packet, timeout = 1.2)
      socket = if Socket.respond_to?(:tcp)
        Socket.tcp(ip.to_s, AnilLanRework::SERVER_PORT, connect_timeout: timeout)
      else
        TCPSocket.new(ip.to_s, AnilLanRework::SERVER_PORT)
      end
      socket.write(AnilLanPureJSON.encode(packet) + "\n")
      deadline = Time.now.to_f + timeout
      buffer = +""
      loop do
        wait = deadline - Time.now.to_f
        break if wait <= 0
        ready = IO.select([socket], nil, nil, wait)
        break unless ready && ready[0]&.include?(socket)
        chunk = socket.recv(4096)
        break if chunk.nil? || chunk.empty?
        buffer << chunk
        next unless (idx = buffer.index("\n"))
        line = buffer.slice!(0..idx).to_s.strip
        return AnilLanPureJSON.decode(line) if !line.empty?
      end
      nil
    rescue => e
      AnilLanRework.log("remembered session request error ip=#{ip} #{e.class}: #{e.message}")
      nil
    ensure
      socket.close rescue nil if socket
    end

    def probe_session(entry, player_id = nil)
      row = normalize_entry(entry)
      return nil unless row
      packet = {
        "type"    => "mailbox_probe",
        "host_id" => row["host_id"]
      }
      packet["player_id"] = player_id.to_s if player_id && !player_id.to_s.empty?
      request(row["last_ip"], packet)
    end

    def pull_saved_payout(entry, player_id)
      row = normalize_entry(entry)
      return nil unless row
      return nil if player_id.to_s.empty?
      request(row["last_ip"], {
        "type"      => "mailbox_pull",
        "host_id"   => row["host_id"],
        "player_id" => player_id.to_s
      })
    end
  end
end

module AnilLanRework
  module Codec
    module_function

    def encode(packet)
      AnilLanPureJSON.encode(packet) + "\n"
    end

    def decode(line)
      AnilLanPureJSON.decode(line)
    rescue
      nil
    end
  end
end

unless defined?(Mutex)
  class Mutex
    def synchronize
      yield
    end
  end
end

unless defined?(LanCableReworkServer)
  class LanCableReworkServer
    def initialize(bind_ip = "0.0.0.0")
      @bind_ip = bind_ip
      @clients = {}
      @mutex = Mutex.new
      @host_id = nil
      @session_token = nil
      @last_snapshot = nil
      @server_socket = nil
      @discovery_socket = nil
      @host_machine_name = begin Socket.gethostname.to_s rescue "Host" end
    end

    def run
      unless @server_socket
        # Sempre escutamos em todas as redes para evitar bloqueios de firewall específicos,
        # mas usamos o @bind_ip para nos identificarmos na rede (discovery).
        @server_socket = TCPServer.new("0.0.0.0", AnilLanRework::SERVER_PORT)
        @server_socket.setsockopt(Socket::SOL_SOCKET, Socket::SO_REUSEADDR, true) rescue nil
      end
      start_discovery_listener
      AnilLanRework.log("embedded server listening on ALL (0.0.0.0) port=#{AnilLanRework::SERVER_PORT} advertising=#{@bind_ip}")
      loop do
        socket = @server_socket.accept
        Thread.new(socket) { |client_socket| handle_client(client_socket) }
      end
    end

    def start_discovery_listener
      return if @discovery_thread&.alive?
      @discovery_thread = Thread.new do
        @discovery_socket ||= UDPSocket.new
        @discovery_socket.setsockopt(Socket::SOL_SOCKET, Socket::SO_REUSEADDR, true) rescue nil
        @discovery_socket.bind("0.0.0.0", AnilLanRework::DISCOVERY_PORT)
        loop do
          data, addr = @discovery_socket.recvfrom(4096)
          packet = AnilLanPureJSON.decode(data.to_s.strip)
          next unless packet.is_a?(Hash) && packet["type"].to_s == "discover_host" && packet["magic"].to_s == AnilLanRework::DISCOVERY_MAGIC
          response = discovery_response
          @discovery_socket.send(AnilLanPureJSON.encode(response), 0, addr[3], addr[1]) rescue nil if response
        end
      end
    end

    def discovery_response
      host_row, host_id, session_token = nil, nil, nil
      @mutex.synchronize do
        host_id = @host_id
        session_token = @session_token
        host_row = @clients[@host_id] if @host_id
      end
      return nil if host_id.nil? || session_token.nil?
      # Se o bind_ip for específico, anunciamos ele. Caso contrário, tentamos o primeiro IP não-loopback.
      announced_ip = (@bind_ip && @bind_ip != "0.0.0.0") ? @bind_ip : (Socket.ip_address_list.find { |ai| ai.ipv4? && !ai.ipv4_loopback? }&.ip_address || "")

      {
        "type"          => "discover_ack",
        "magic"         => AnilLanRework::DISCOVERY_MAGIC,
        "server_port"   => AnilLanRework::SERVER_PORT,
        "ip"            => announced_ip,
        "host_id"       => host_id.to_s,
        "display_id"    => host_row ? host_row[:display_id].to_s : "",
        "host_name"     => host_row ? host_row[:name].to_s : @host_machine_name,
        "session_token" => session_token.to_s
      }
    end

    def handle_client(socket)
      player_id = nil
      buffer = +""
      loop do
        chunk = socket.recv(4096)
        break if chunk.nil? || chunk.empty?
        buffer << chunk
        while (idx = buffer.index("\n"))
          line = buffer.slice!(0..idx).to_s.strip
          next if line.empty?
          packet = AnilLanPureJSON.decode(line)
          next unless packet.is_a?(Hash)
          
          case packet["type"]
          when "join"
            joined_id = handle_join(socket, packet)
            player_id = joined_id if joined_id && !joined_id.to_s.empty?
          when "player_state"
            next if player_id.to_s.empty?
            if @session_token && packet.key?("session") &&
               !packet["session"].to_s.empty? &&
               packet["session"].to_s != @session_token.to_s
              next
            end
            update_player_state(packet)
            broadcast(packet, except: player_id)
          when "world_snapshot"
            next if player_id.to_s.empty?
            if @session_token && packet.key?("session") &&
               !packet["session"].to_s.empty? &&
               packet["session"].to_s != @session_token.to_s
              next
            end
            if player_id == @host_id
              @last_snapshot = packet
              broadcast(packet, except: player_id)
            end
          when "ping"
            send_to(player_id, { "type" => "pong", "session" => @session_token })
          else
            next if player_id.to_s.empty?
            if @session_token && packet.key?("session") &&
               !packet["session"].to_s.empty? &&
               packet["session"].to_s != @session_token.to_s
              next
            end
            packet["to_id"] ? send_to(packet["to_id"].to_s, packet) : broadcast(packet, except: player_id)
          end
        end
      end
    ensure
      remove_client(player_id, socket) if player_id
      socket.close rescue nil
    end

    def handle_join(socket, packet)
      player_id = packet["internal_id"].to_s
      is_host = packet["host"] == true
      duplicate = false
      replaced_socket = nil

      @mutex.synchronize do
        if @clients.key?(player_id)
          if is_host
            duplicate = true
          else
            replaced_socket = @clients[player_id][:socket]
          end
        end
        unless duplicate
          @clients[player_id] = {
            :socket      => socket,
            :internal_id => player_id,
            :display_id  => packet["display_id"].to_s,
            :name        => packet["name"].to_s,
            :map_id      => packet["map_id"].to_i,
            :x           => packet["x"].to_i,
            :y           => packet["y"].to_i,
            :real_x      => packet["real_x"].to_i,
            :real_y      => packet["real_y"].to_i,
            :dir         => packet["dir"].to_i <= 0 ? 2 : packet["dir"].to_i,
            :pattern     => packet["pattern"].to_i,
            :char        => packet["char"].to_s,
            :follower    => packet["follower"].to_s,
            :status      => packet["status"].to_s,
            :battle_busy => packet["battle_busy"] == true,
            :menu_open   => packet["menu_open"] == true
          }
          if is_host || @host_id.nil?
            @host_id = player_id
            @session_token = make_token
          end
        end
      end

      if duplicate
        socket.write(AnilLanPureJSON.encode({ "type" => "error", "message" => "ID duplicado" }) + "\n") rescue nil
        return nil
      end

      if replaced_socket && replaced_socket != socket
        replaced_socket.close rescue nil
      end

      send_to(player_id, {
        "type"          => "join_ack",
        "host_id"       => @host_id,
        "session_token" => @session_token,
        "players"       => snapshot_players
      })
      broadcast({
        "type"        => "peer_joined",
        "peer_id"     => player_id,
        "internal_id" => player_id,
        "display_id"  => packet["display_id"].to_s,
        "name"        => packet["name"].to_s,
        "map_id"      => packet["map_id"].to_i,
        "x"           => packet["x"].to_i,
        "y"           => packet["y"].to_i,
        "real_x"      => packet["real_x"].to_i,
        "real_y"      => packet["real_y"].to_i,
        "dir"         => packet["dir"].to_i,
        "pattern"     => packet["pattern"].to_i,
        "char"        => packet["char"].to_s,
        "follower"    => packet["follower"].to_s,
        "status"      => packet["status"],
        "battle_busy" => packet["battle_busy"] == true,
        "menu_open"   => packet["menu_open"] == true
      }, except: player_id)
      send_to(player_id, @last_snapshot) if @last_snapshot && player_id != @host_id
      player_id
    end

    def update_player_state(packet)
      @mutex.synchronize do
        row = @clients[packet["sender_id"].to_s]
        if row
          row[:map_id] = packet["map_id"].to_i
          row[:x] = packet["x"].to_i
          row[:y] = packet["y"].to_i
          row[:real_x] = packet["real_x"].to_i if packet.key?("real_x")
          row[:real_y] = packet["real_y"].to_i if packet.key?("real_y")
          row[:dir] = packet["dir"].to_i
          row[:pattern] = packet["pattern"].to_i if packet.key?("pattern")
          row[:char] = packet["char"].to_s
          row[:follower] = packet["follower"].to_s
          row[:status] = packet["status"].to_s if packet.key?("status")
          row[:battle_busy] = packet["battle_busy"] == true if packet.key?("battle_busy")
          row[:menu_open] = packet["menu_open"] == true if packet.key?("menu_open")
        end
      end
    end

    def snapshot_players
      @mutex.synchronize do
        @clients.values.map do |row|
          {
            "internal_id" => row[:internal_id],
            "display_id"  => row[:display_id],
            "name"        => row[:name],
            "map_id"      => row[:map_id],
            "x"           => row[:x],
            "y"           => row[:y],
            "real_x"      => row[:real_x],
            "real_y"      => row[:real_y],
            "dir"         => row[:dir],
            "pattern"     => row[:pattern],
            "char"        => row[:char],
            "follower"    => row[:follower],
            "status"      => row[:status],
            "battle_busy" => row[:battle_busy] == true,
            "menu_open"   => row[:menu_open] == true
          }
        end
      end
    end

    def send_to(player_id, packet)
      socket = nil
      @mutex.synchronize { row = @clients[player_id]; socket = row[:socket] if row }
      socket.write(AnilLanPureJSON.encode(packet) + "\n") if socket
    rescue
    end

    def broadcast(packet, except: nil)
      sockets = []
      @mutex.synchronize { @clients.each { |id, row| sockets << row[:socket] unless id == except } }
      encoded = AnilLanPureJSON.encode(packet) + "\n"
      sockets.each { |sock| sock.write(encoded) rescue nil }
    end

    def remove_client(player_id, socket = nil)
      reassigned_host = nil
      removed = false
      @mutex.synchronize do
        row = @clients[player_id]
        if row && (!socket || row[:socket] == socket)
          @clients.delete(player_id)
          removed = true
          if @host_id == player_id
            @host_id = @clients.keys.first
            if @host_id
              @session_token = make_token
              reassigned_host = @host_id
            else
              @session_token = nil
              @last_snapshot = nil
            end
          end
        end
      end
      return unless removed
      broadcast({ "type" => "peer_left", "peer_id" => player_id })
      if reassigned_host
        broadcast({
          "type"          => "session_rehost",
          "host_id"       => reassigned_host,
          "session_token" => @session_token
        })
      end
    end

    def make_token
      "%08x%08x" % [rand(0x1_0000_0000), rand(0x1_0000_0000)]
    end
  end
end

module AnilLanRework
  module CableOrder
    module_function

    # Adapted from CableClub.pokemon_order
    def pokemon_order(client_index)
      case client_index.to_i % 2
      when 0 then [0, 2, 1, 3, 4, 5]
      when 1 then [1, 3, 0, 2, 5, 4]
      else        [0, 2, 1, 3, 4, 5]
      end
    end

    # Adapted from CableClub.pokemon_target_order
    def target_order(_client_index)
      [1, 0, 3, 2, 5, 4]
    end

    def flip_index(index)
      idx = index.to_i
      idx >= 0 ? (idx ^ 1) : idx
    end
  end
end

module AnilLanRework
  module RNG
    class BattleRNG
      attr_reader :seed
      attr_reader :call_count

      def initialize(seed)
        @seed = seed.to_i
        @rng = Random.new(@seed)
        @call_count = 0
      end

      def rand(max = nil)
        @call_count += 1
        return @rng.rand if max.nil?
        @rng.rand(max)
      end

      def snapshot
        { "seed" => @seed, "calls" => @call_count }
      end

      def restore(snapshot)
        return unless snapshot.is_a?(Hash)
        @seed = snapshot["seed"].to_i
        @rng = Random.new(@seed)
        @call_count = 0
        snapshot["calls"].to_i.times do
          @rng.rand(2_147_483_647)
          @call_count += 1
        end
      end
    end
  end
end

class AnilLanRework::RemotePeer
  attr_accessor :internal_id, :display_id, :name, :map_id, :x, :y, :dir, :char_name, :follower_char, :party_blob, :trade_index, :trade_confirmed, :pattern, :character_index, :real_x, :real_y, :sprite_size, :opacity, :blend_type, :animation_id, :transparent, :battle_busy, :menu_open, :status_id, :remote_follower_visual

  def initialize
    @internal_id     = ""
    @display_id      = ""
    @name            = ""
    @map_id          = -1
    @x               = 0
    @y               = 0
    @dir             = 2
    @char_name       = "boy_walk"
    @follower_char   = ""
    @party_blob      = []
    @trade_index     = nil
    @trade_confirmed = false
    @pattern         = 0
    @character_index = 0
    @real_x          = 0
    @real_y          = 0
    @target_x        = 0
    @target_y        = 0
    @sprite_size     = [0, 0]
    @opacity         = 255
    @blend_type      = 0
    @animation_id    = 0
    @transparent     = false
    @battle_busy     = false
    @menu_open       = false
    @status_id       = nil
    @remote_follower_visual = false
    @anim_count      = 0
    @moving          = false
    @initialized_pos = false
  end

  def apply_state_hash(packet)
    @display_id    = packet["display_id"].to_s if packet.key?("display_id")
    @name          = packet["name"].to_s if packet.key?("name")
    @map_id        = packet["map_id"].to_i if packet.key?("map_id")
    @x             = packet["x"].to_i if packet.key?("x")
    @y             = packet["y"].to_i if packet.key?("y")
    @dir           = packet["dir"].to_i if packet.key?("dir")
    @char_name     = packet["char"].to_s if packet.key?("char")
    @follower_char = packet["follower"].to_s if packet.key?("follower")
    @party_blob    = Array(packet["party"]) if packet.key?("party")
    @battle_busy   = packet["battle_busy"] == true if packet.key?("battle_busy")
    @menu_open     = packet["menu_open"] == true if packet.key?("menu_open")
    if packet.key?("status")
      raw = packet["status"].to_s
      @status_id = raw.empty? ? nil : raw.to_sym
    end
  end

  def trx; Game_Map::REAL_RES_X rescue 128; end
  def try; Game_Map::REAL_RES_Y rescue 128; end
  def direction; @dir; end
  def direction=(v); @dir = v.to_i; end
  def character_name; @char_name; end
  def character_name=(v); @char_name = v.to_s; end

  def occupied_reason
    return :battle if @battle_busy == true
    return :menu if @menu_open == true
    nil
  end

  def update_from_packet(packet)
    if packet.key?("map_id")
      new_map_id = packet["map_id"].to_i
      @initialized_pos = false if @map_id != new_map_id
      @map_id = new_map_id
    end
    @dir = packet["dir"].to_i if packet.key?("dir")
    @pattern = packet["pattern"].to_i if packet.key?("pattern")
    self.character_name = packet["char"] if packet.key?("char") && !packet["char"].to_s.empty?
    @follower_char = packet["follower"].to_s if packet.key?("follower")
    @battle_busy = packet["battle_busy"] == true if packet.key?("battle_busy")
    @menu_open = packet["menu_open"] == true if packet.key?("menu_open")
    if packet.key?("status")
      raw = packet["status"].to_s
      @status_id = raw.empty? ? nil : raw.to_sym
    end
    if packet.key?("real_x")
      @target_x = packet["real_x"].to_i
    elsif packet.key?("x")
      @target_x = packet["x"].to_i * trx
      @x = packet["x"].to_i if !@initialized_pos
    end
    if packet.key?("real_y")
      @target_y = packet["real_y"].to_i
    elsif packet.key?("y")
      @target_y = packet["y"].to_i * try
      @y = packet["y"].to_i if !@initialized_pos
    end
    @x = packet["x"].to_i if packet.key?("x")
    @y = packet["y"].to_i if packet.key?("y")
    unless @initialized_pos
      @real_x = @target_x
      @real_y = @target_y
      @initialized_pos = true
    end
  end

  def update_anim
    dx = @target_x - @real_x
    dy = @target_y - @real_y
    distance = [dx.abs, dy.abs].max
    base_step = [(trx / 7.0).ceil, 1].max
    step = [[(distance / 2.5).ceil, base_step].max, trx].min
    if dx.abs > 0 || dy.abs > 0
      @real_x += (dx > 0 ? [step, dx].min : [-step, dx].max)
      @real_y += (dy > 0 ? [step, dy].min : [-step, dy].max)
      @moving = true
    else
      @moving = false
    end
    @x = @real_x / trx
    @y = @real_y / try
    if @moving
      @anim_count += 1
      if @anim_count >= 2
        @anim_count = 0
        @pattern = (@pattern + 1) % 4
      end
    else
      @pattern = 0
      @anim_count = 0
    end
  end

  def jumping?; false; end
  def jump_count; 0; end
  def jump_distance; 0; end
  def jump_distance_left; 0; end
  def jump_peak; 1; end
  def shows_shadow?(_r = false); true; end
  def moving?; @moving; end
  def move_speed; 3; end
  def map; $game_map; end
  def screen_x; ((@real_x.to_f - $game_map.display_x) / (Game_Map::X_SUBPIXELS rescue 4)).round + (Game_Map::TILE_WIDTH rescue 32) / 2; end
  def screen_y_ground; ((@real_y.to_f - $game_map.display_y) / (Game_Map::Y_SUBPIXELS rescue 4)).round + (Game_Map::TILE_HEIGHT rescue 32); end
  def screen_y; screen_y_ground; end
  def screen_z(_h = 0); screen_y_ground; end
  def bush_depth; 0; end
  def tile_id; 0; end
  def x_offset; 0; end
  def y_offset; 0; end
  def bob_height; 0; end
  def pattern_surf; @pattern; end
  def should_update?; true; end
  def name; @name.to_s; end
  def character_hue; 0; end
  def walk_anime; true; end
  def step_anime; false; end
  def anime_count; @anim_count; end
  def width; 1; end
  def height; 1; end
end
class AnilLanRework::Connection
  attr_reader :session_token, :host_id, :last_error, :ip

  def initialize
    @socket            = nil
    @buffer            = +""
    @incoming          = []
    @connected         = false
    @join_ack_received = false
    @session_token     = nil
    @host_id           = nil
    @last_error        = nil
    @frame_counter     = 0
    @send_batch        = +""
    @ip                = nil
  end

  def connected?
    @connected == true
  end

  def connect(ip, internal_id:, display_id:, player_name:, char_name:, is_host:)
    @ip = ip
    initial_state = {}
    if defined?(AnilLanRework::WorldSync)
      initial_state = AnilLanRework::WorldSync.capture_player_state || {}
    end
    connect_timeout = [[AnilLanRework::JOIN_TIMEOUT.to_f / 2.0, 3.0].max, 8.0].min
    @socket = if Socket.respond_to?(:tcp)
      Socket.tcp(ip.to_s, AnilLanRework::SERVER_PORT, connect_timeout: connect_timeout)
    else
      TCPSocket.new(ip.to_s, AnilLanRework::SERVER_PORT)
    end
    @socket.setsockopt(Socket::IPPROTO_TCP, Socket::TCP_NODELAY, 1)
    @connected = true
    @buffer = +""
    @incoming = []
    @send_batch = +""
    @join_ack_received = false
    @session_token = nil
    @host_id = nil
    @last_error = nil
    send_packet("join",
      "internal_id" => internal_id,
      "display_id"  => display_id,
      "name"        => player_name,
      "char"        => char_name.to_s,
      "host"        => is_host ? true : false,
      "map_id"      => initial_state["map_id"] || (($game_map && $game_map.map_id) || -1),
      "x"           => initial_state["x"] || ($game_player&.x || 0),
      "y"           => initial_state["y"] || ($game_player&.y || 0),
      "real_x"      => initial_state["real_x"] || ($game_player&.real_x || 0),
      "real_y"      => initial_state["real_y"] || ($game_player&.real_y || 0),
      "dir"         => initial_state["dir"] || ($game_player&.direction || 2),
      "pattern"     => initial_state["pattern"] || ($game_player&.pattern || 0),
      "follower"    => initial_state["follower"] || "",
      "status"      => initial_state["status"],
      "battle_busy" => initial_state["battle_busy"] == true,
      "menu_open"   => initial_state["menu_open"] == true
    )
    flush_batch
    wait_for_join_ack
  rescue => e
    @last_error = e.message
    disconnect
    false
  end

  def disconnect
    @connected = false
    @socket.close rescue nil
    @socket = nil
    @send_batch = +""
  end

  def tick
    return unless connected?
    @frame_counter += 1
    read_packets
    send_packet("ping") if (@frame_counter % AnilLanRework::KEEPALIVE_TICK).zero?
    flush_batch
  end

  def send_packet(type, payload = {})
    return unless connected?
    packet = payload.merge(
      "type"      => type,
      "session"   => @session_token,
      "sender_id" => AnilLanRework.self_internal_id,
      "frame"     => Graphics.frame_count
    )
    encoded = AnilLanRework::Codec.encode(packet)
    case type.to_s
    when "world_snapshot", "world_event_stream", "ping"
      @send_batch ||= +""
      @send_batch << encoded
    else
      @socket.write(encoded)
    end
  rescue => e
    @last_error = e.message
    disconnect
  end

  def flush_batch
    return unless connected?
    return if !@send_batch || @send_batch.empty?
    @socket.write(@send_batch)
    @send_batch = +""
  rescue => e
    @last_error = e.message
    disconnect
  end

  def read_packets
    loop do
      begin
        ready = IO.select([@socket], nil, nil, 0)
        break unless ready && ready[0].include?(@socket)
        chunk = @socket.recv(8192)
        raise IOError, "server disconnected" if chunk.nil? || chunk.empty?
        @buffer << chunk
      rescue Errno::EAGAIN, Errno::EWOULDBLOCK
      rescue StandardError
        break
      end
    end

    while (idx = @buffer.index("\n"))
      line = @buffer.slice!(0..idx)
      packet = AnilLanRework::Codec.decode(line.to_s.strip)
      next unless packet.is_a?(Hash)
      handle_packet(packet)
    end
  rescue => e
    @last_error = e.message
    disconnect
  end

  def handle_packet(packet)
    case packet["type"]
    when "join_ack"
      @join_ack_received = true
      @session_token = packet["session_token"].to_s
      @host_id = packet["host_id"].to_s
      AnilLanRework.log("join_ack host=#{@host_id} session=#{@session_token} players=#{Array(packet["players"]).length}")
      Array(packet["players"]).each do |peer_hash|
        next unless peer_hash.is_a?(Hash)
        peer_id = peer_hash["internal_id"].to_s
        next if peer_id.empty? || peer_id == AnilLanRework.self_internal_id
        peer = (AnilLanRework.players[peer_id] ||= AnilLanRework::RemotePeer.new)
        peer.internal_id = peer_id
        peer.apply_state_hash(peer_hash)
        peer.update_from_packet(peer_hash)
        AnilLanRework.log("join_ack peer cached peer=#{peer_id} map=#{peer.map_id} x=#{peer.x} y=#{peer.y} char=#{peer.char_name}")
      end
    when "error"
      @last_error = packet["message"].to_s
      disconnect
    when "session_rehost"
      @host_id = packet["host_id"].to_s
      @session_token = packet["session_token"].to_s if packet["session_token"]
    else
      if @session_token && packet.key?("session") && packet["session"].to_s != @session_token.to_s
        AnilLanRework.log("ignored packet foreign session type=#{packet["type"]} sender=#{packet["sender_id"]} session=#{packet["session"]} expected=#{@session_token}")
        return
      end
      @incoming << packet
    end
  end

  def wait_for_join_ack(timeout = AnilLanRework::JOIN_TIMEOUT)
    started = Time.now.to_f
    until @join_ack_received
      tick
      return false unless connected?
      return false unless @last_error.to_s.empty?
      if Time.now.to_f - started >= timeout
        @last_error = "join handshake timeout"
        disconnect
        return false
      end
      sleep(0.02)
    end
    true
  end

  def next_packet(expected_type = nil)
    index = @incoming.index do |packet|
      expected_type.nil? || packet["type"].to_s == expected_type.to_s
    end
    index ? @incoming.delete_at(index) : nil
  end

  def drain
    while (packet = next_packet)
      yield packet if block_given?
    end
  end
end


module AnilLanRework
  module Serializer
    module_function

    def dump_marshaled(object)
      [Marshal.dump(object)].pack("m0")
    rescue
      nil
    end

    def load_marshaled(blob)
      return nil if blob.nil? || blob.to_s.empty?
      Marshal.load(blob.unpack1("m0"))
    rescue
      nil
    end

    def has_key?(blob, key)
      blob.is_a?(Hash) && (blob.key?(key) || blob.key?(key.to_sym))
    end

    def fetch_value(blob, key)
      return nil unless blob.is_a?(Hash)
      return blob[key] if blob.key?(key)
      blob[key.to_sym]
    end

    def present_id(value)
      return nil if value.nil?
      text = value.to_s.strip
      return nil if text.empty?
      text.to_sym
    rescue
      nil
    end

    def bool_value(value)
      return true if value == true
      return false if value == false || value.nil?
      return true if value.to_s.strip.downcase == "true"
      false
    end

    def serialize_stat_hash(stats)
      data = {}
      return data unless stats.is_a?(Hash)
      stats.each do |key, value|
        data[key.to_s] = value.to_i
      end
      data
    end

    def apply_stat_hash(target_stats, blob)
      return unless target_stats.is_a?(Hash)
      return unless blob.is_a?(Hash)
      blob.each do |key, value|
        target_stats[key.to_sym] = value.to_i
      end
    end

    def serialize_move(move)
      return nil unless move
      {
        "id"   => move.id.to_s,
        "pp"   => move.pp.to_i,
        "ppup" => move.ppup.to_i
      }
    rescue
      nil
    end

    def deserialize_move(blob)
      move_id = if blob.is_a?(Hash)
                  present_id(fetch_value(blob, "id"))
                else
                  present_id(blob)
                end
      return nil unless move_id
      move = Pokemon::Move.new(move_id)
      if blob.is_a?(Hash)
        move.ppup = fetch_value(blob, "ppup").to_i if has_key?(blob, "ppup")
        move.pp   = fetch_value(blob, "pp").to_i if has_key?(blob, "pp")
      end
      move
    rescue
      nil
    end

    def legacy_deserialize_pokemon(blob)
      return nil unless blob.is_a?(Hash)
      species = present_id(fetch_value(blob, "species"))
      return nil unless species
      level = fetch_value(blob, "level").to_i
      level = 1 if level <= 0
      pkmn = Pokemon.new(species, level)
      if has_key?(blob, "form")
        form_value = fetch_value(blob, "form").to_i
        if pkmn.respond_to?(:form_simple=)
          pkmn.form_simple = form_value
        else
          pkmn.form = form_value
        end
      end
      Array(fetch_value(blob, "moves")).each_with_index do |move_blob, move_index|
        move = deserialize_move(move_blob)
        next unless move
        pkmn.moves[move_index] = move
      end
      ability = present_id(fetch_value(blob, "ability"))
      item = present_id(fetch_value(blob, "item"))
      pkmn.ability = ability if ability
      pkmn.item = item if item
      pkmn.calc_stats rescue nil
      pkmn
    rescue
      nil
    end

    def serialize_pokemon(pkmn)
      return nil unless pkmn
      status_id = pkmn.status rescue nil
      status_id = nil if status_id.to_s.empty? || status_id.to_sym == :NONE
      {
        "species"       => pkmn.species.to_s,
        "level"         => pkmn.level.to_i,
        "exp"           => pkmn.exp.to_i,
        "form"          => (pkmn.respond_to?(:form_simple) ? pkmn.form_simple : pkmn.form).to_i,
        "name"          => pkmn.name.to_s,
        "hp"            => pkmn.hp.to_i,
        "totalhp"       => pkmn.totalhp.to_i,
        "stats"         => (serialize_stat_hash(pkmn.stats) rescue {}),
        "status"        => status_id ? status_id.to_s : nil,
        "status_count"  => pkmn.statusCount.to_i,
        "gender"        => pkmn.gender.nil? ? nil : pkmn.gender.to_i,
        "shiny"         => pkmn.shiny? ? true : false,
        "super_shiny"   => pkmn.respond_to?(:super_shiny?) ? (pkmn.super_shiny? ? true : false) : false,
        "ability_index" => pkmn.ability_index.nil? ? nil : pkmn.ability_index.to_i,
        "ability"       => (pkmn.ability_id ? pkmn.ability_id.to_s : nil),
        "nature"        => (pkmn.nature_id ? pkmn.nature_id.to_s : nil),
        "item"          => (pkmn.item_id ? pkmn.item_id.to_s : nil),
        "poke_ball"     => (pkmn.poke_ball ? pkmn.poke_ball.to_s : nil),
        "happiness"     => pkmn.happiness.to_i,
        "personal_id"   => pkmn.personalID.to_i,
        "iv"            => serialize_stat_hash(pkmn.iv),
        "ev"            => serialize_stat_hash(pkmn.ev),
        "moves"         => Array(pkmn.moves).map { |move| serialize_move(move) },
        "first_moves"   => Array(pkmn.first_moves).map { |move_id| move_id.to_s }
      }
    rescue
      nil
    end

    def apply_pokemon_blob(pkmn, blob)
      return nil unless pkmn
      return nil unless blob.is_a?(Hash)

      if has_key?(blob, "form")
        form_value = fetch_value(blob, "form").to_i
        if pkmn.respond_to?(:form_simple=)
          pkmn.form_simple = form_value
        else
          pkmn.form = form_value
        end
      end

      if has_key?(blob, "exp")
        pkmn.exp = fetch_value(blob, "exp").to_i
      elsif has_key?(blob, "level")
        pkmn.level = fetch_value(blob, "level").to_i rescue nil
      end

      pkmn.personalID = fetch_value(blob, "personal_id").to_i if has_key?(blob, "personal_id")
      pkmn.name = AnilLanPureJSON.normalize_string(fetch_value(blob, "name")) if has_key?(blob, "name")
      pkmn.gender = fetch_value(blob, "gender").to_i if has_key?(blob, "gender") && !fetch_value(blob, "gender").nil?

      if has_key?(blob, "ability_index") && !fetch_value(blob, "ability_index").nil?
        pkmn.ability_index = fetch_value(blob, "ability_index").to_i
      elsif has_key?(blob, "ability")
        pkmn.ability = present_id(fetch_value(blob, "ability"))
      end

      pkmn.nature = present_id(fetch_value(blob, "nature")) if has_key?(blob, "nature")
      pkmn.item = present_id(fetch_value(blob, "item")) if has_key?(blob, "item")
      pkmn.poke_ball = present_id(fetch_value(blob, "poke_ball")) if has_key?(blob, "poke_ball")
      pkmn.happiness = fetch_value(blob, "happiness").to_i if has_key?(blob, "happiness")

      if has_key?(blob, "shiny")
        shiny = bool_value(fetch_value(blob, "shiny"))
        begin
          pkmn.shiny = shiny
        rescue
          pkmn.instance_variable_set(:@shiny, shiny)
        end
      end
      if has_key?(blob, "super_shiny") && pkmn.respond_to?(:super_shiny=)
        pkmn.super_shiny = bool_value(fetch_value(blob, "super_shiny"))
      end

      apply_stat_hash(pkmn.iv, fetch_value(blob, "iv"))
      apply_stat_hash(pkmn.ev, fetch_value(blob, "ev"))

      if has_key?(blob, "moves")
        moves = []
        Array(fetch_value(blob, "moves")).each_with_index do |move_blob, move_index|
          moves[move_index] = deserialize_move(move_blob)
        end
        pkmn.moves = moves
      end
      if has_key?(blob, "first_moves")
        pkmn.first_moves = Array(fetch_value(blob, "first_moves")).map { |move_id| present_id(move_id) }.compact
      end

      pkmn.calc_stats rescue nil

      # Force stats parity from network blob to prevent calculation desyncs
      if has_key?(blob, "stats")
        apply_stat_hash(pkmn.stats, fetch_value(blob, "stats")) rescue nil
      end
      if has_key?(blob, "totalhp")
        thp = fetch_value(blob, "totalhp").to_i
        begin
          pkmn.totalhp = thp
        rescue
          pkmn.instance_variable_set(:@totalhp, thp) rescue nil
        end
      end

      if has_key?(blob, "status")
        status_id = present_id(fetch_value(blob, "status"))
        if status_id.nil? || status_id == :NONE
          pkmn.heal_status rescue nil
        else
          pkmn.status = status_id rescue nil
        end
      end
      pkmn.statusCount = fetch_value(blob, "status_count").to_i if has_key?(blob, "status_count")
      pkmn.hp = fetch_value(blob, "hp").to_i if has_key?(blob, "hp")
      pkmn
    end

    def deserialize_pokemon(blob, target = nil)
      return legacy_deserialize_pokemon(blob) unless blob.is_a?(Hash)
      species = present_id(fetch_value(blob, "species"))
      return nil unless species
      pkmn = target
      if !pkmn || !pkmn.respond_to?(:species) || pkmn.species.to_s != species.to_s
        level = fetch_value(blob, "level").to_i
        level = 1 if level <= 0
        pkmn = Pokemon.new(species, level)
      end
      apply_pokemon_blob(pkmn, blob)
    rescue
      nil
    end

    def serialize_party(party)
      Array(party).map { |pkmn| serialize_pokemon(pkmn) }.compact
    end

    def deserialize_party(data)
      Array(data).map { |blob| deserialize_pokemon(blob) }.compact
    end

    def serialize_trainers(trainers)
      Array(trainers).map do |trainer|
        next nil unless trainer
        dump_marshaled(trainer)
      rescue
        nil
      end.compact
    end

    def deserialize_trainers(data)
      Array(data).map do |blob|
        load_marshaled(blob)
      rescue
        nil
      end.compact
    end
  end
end

module AnilLanRework
  module WorldSync
    EVENT_INTERP_SPEED_X = AnilLanRework::REMOTE_INTERP_SPEED_X
    EVENT_INTERP_SPEED_Y = AnilLanRework::REMOTE_INTERP_SPEED_Y
    EVENT_TELEPORT_THRESHOLD = AnilLanRework::REMOTE_TELEPORT_THRESHOLD_TILES
    @revision = 0
    @authoritative_map_id = nil
    @pending_snapshot = nil
    @pending_event_stream = nil
    @event_stream_cache = {}
    @event_stream_map_id = nil
    @switch_cache = {}
    @self_switch_cache = {}
    @spawn_authority_cache = {}
    @spawn_authority_cache_frame = -1
    @host_reported_map_id = nil
    @host_reported_map_frame = -1

    class << self
      attr_accessor :authoritative_map_id
      attr_accessor :host_reported_map_id
      attr_accessor :host_reported_map_frame
      attr_accessor :pending_snapshot
      attr_accessor :pending_event_stream
      attr_accessor :event_stream_cache
      attr_accessor :event_stream_map_id
      attr_accessor :switch_cache
      attr_accessor :self_switch_cache
      attr_accessor :spawn_authority_cache
      attr_accessor :spawn_authority_cache_frame
    end

    module_function

    def capture_player_state
      return nil unless $game_map && $game_player
      real_res_x = Game_Map::REAL_RES_X rescue 128
      real_res_y = Game_Map::REAL_RES_Y rescue 128
      follower_status = begin
        pkmn = defined?($player) && $player ? $player.party&.first : nil
        raw = pkmn ? (pkmn.status rescue nil) : nil
        raw = nil if raw.to_s.empty? || raw.to_sym == :NONE rescue false
        raw ? raw.to_s : nil
      rescue
        nil
      end
      {
        "internal_id" => AnilLanRework.self_internal_id,
        "display_id"  => AnilLanRework.self_display_id,
        "name"        => AnilLanRework.self_name,
        "map_id"      => $game_map.map_id,
        "x"           => $game_player.x,
        "y"           => $game_player.y,
        "real_x"      => ($game_player.real_x rescue ($game_player.x * real_res_x)),
        "real_y"      => ($game_player.real_y rescue ($game_player.y * real_res_y)),
        "dir"         => $game_player.direction,
        "pattern"     => ($game_player.pattern rescue 0),
        "char"        => $game_player.character_name.to_s,
        "follower"    => resolve_follower_char,
        "status"      => follower_status,
        "battle_busy" => AnilLanRework::BattleSync.local_player_busy?,
        "menu_open"   => (($game_temp && $game_temp.in_menu) ? true : false)
      }
    end

    def capture_event_state(event)
      data = {
        "x"      => event.x,
        "y"      => event.y,
        "real_x" => event.real_x,
        "real_y" => event.real_y,
        "dir"    => event.direction,
        "pattern"=> event.pattern,
        "char"   => event.character_name.to_s,
        "page"   => (event.instance_variable_get(:@page_index) || -1).to_i,
        "through"=> (event.through ? 1 : 0)
      }
      if defined?(Game_PokeEvent) && event.is_a?(Game_PokeEvent)
        data["is_poke"] = true
        data["pkmn"] = AnilLanRework::Serializer.serialize_pokemon(event.pokemon) if event.pokemon
      end
      data
    end

    def capture_event_state_light(event)
      data = {
        "x"       => event.x,
        "y"       => event.y,
        "real_x"  => event.real_x,
        "real_y"  => event.real_y,
        "dir"     => event.direction,
        "pattern" => event.pattern,
        "char"    => event.character_name.to_s,
        "page"    => (event.instance_variable_get(:@page_index) || -1).to_i,
        "through" => (event.through ? 1 : 0)
      }
      if defined?(Game_PokeEvent) && event.is_a?(Game_PokeEvent)
        data["is_poke"] = true
      end
      data
    end

    def reset_event_stream_cache_if_needed
      current_map_id = ($game_map && $game_map.map_id) || -1
      if @event_stream_map_id != current_map_id
        @event_stream_map_id = current_map_id
        @event_stream_cache = {}
      end
    end

    def resolve_follower_char
      visible_char = resolve_visible_follower_char
      return visible_char unless visible_char.empty?
      return "" unless defined?($player) && $player && $player.party && $player.party.first
      pkmn = $player.party.first
      species = pkmn.species.to_s
      form = (pkmn.respond_to?(:form_simple) ? pkmn.form_simple : pkmn.form).to_i rescue 0
      suffix = form > 0 ? "_#{form}" : ""
      if pkmn.shiny?
        shiny_path = "Followers shiny/#{species}#{suffix}"
        return shiny_path if pbResolveBitmap("Graphics/Characters/#{shiny_path}") rescue nil
      end
      default_path = "Followers/#{species}#{suffix}"
      return default_path if pbResolveBitmap("Graphics/Characters/#{default_path}") rescue nil
      fallback_path = "Followers/#{species}"
      return fallback_path if pbResolveBitmap("Graphics/Characters/#{fallback_path}") rescue nil
      ""
    rescue
      ""
    end

    def resolve_visible_follower_char
      followers = nil
      followers = $game_temp.followers if defined?($game_temp) && $game_temp && $game_temp.respond_to?(:followers)
      visible = followers.visible_followers if followers && followers.respond_to?(:visible_followers)
      follower = Array(visible).first
      return "" unless follower && follower.respond_to?(:character_name)
      follower.character_name.to_s
    rescue
      ""
    end

    def capture_switches
      out = {}
      (1..2000).each do |index|
        value = $game_switches[index] rescue nil
        @switch_cache[index] = value
        out[index.to_s] = value if value
      end
      out
    end

    def capture_switches_full
      out = {}
      (1..2000).each do |index|
        value = $game_switches[index] rescue nil
        @switch_cache[index] = value
        out[index.to_s] = value if value
      end
      out
    end

    def capture_switches_delta
      out = {}
      (1..2000).each do |index|
        value = $game_switches[index] rescue nil
        next if !value && !@switch_cache.key?(index)
        next if value == @switch_cache[index]
        @switch_cache[index] = value
        out[index.to_s] = value
      end
      out
    end

    def capture_self_switches
      out = {}
      raw = $game_self_switches.instance_variable_get(:@data) rescue {}
      raw.each do |key, value|
        cache_key = "#{key[0]}_#{key[1]}_#{key[2]}"
        @self_switch_cache[cache_key] = value
        out[cache_key] = true if value
      end
      out
    end

    def capture_self_switches_delta
      out = {}
      raw = $game_self_switches.instance_variable_get(:@data) rescue {}
      live_keys = {}
      raw.each do |key, value|
        cache_key = "#{key[0]}_#{key[1]}_#{key[2]}"
        live_keys[cache_key] = true
        next if value == @self_switch_cache[cache_key]
        @self_switch_cache[cache_key] = value
        out[cache_key] = value ? true : false
      end
      @self_switch_cache.keys.each do |cache_key|
        next if live_keys[cache_key]
        next if @self_switch_cache[cache_key] == false
        @self_switch_cache[cache_key] = false
        out[cache_key] = false
      end
      out
    end

    def capture_events
      out = {}
      reset_event_stream_cache_if_needed
      $game_map.events.each do |event_id, event|
        next unless event
        out[event_id.to_s] = capture_event_state(event)
      end
      out
    end

    def capture_events_light
      out = {}
      reset_event_stream_cache_if_needed
      $game_map.events.each do |event_id, event|
        next unless event
        out[event_id.to_s] = capture_event_state_light(event)
      end
      out
    end

    def capture_event_deltas
      out = {}
      live_ids = {}
      reset_event_stream_cache_if_needed
      $game_map.events.each do |event_id, event|
        next unless event
        key = event_id.to_s
        live_ids[key] = true
        state = capture_event_state(event)
        state.delete("pkmn")
        previous = @event_stream_cache[key]
        next if previous == state
        @event_stream_cache[key] = state
        out[key] = state
      end
      @event_stream_cache.keys.each do |key|
        @event_stream_cache.delete(key) unless live_ids[key]
      end
      out
    end

    def build_snapshot
      return nil unless $game_map && $game_player
      @revision += 1
      force_full_sw = (@revision <= 1) || (@revision % 20 == 0)
      {
        "type"       => "world_snapshot",
        "revision"   => @revision,
        "host_id"    => AnilLanRework.self_internal_id,
        "map_id"     => $game_map.map_id,
        "host_state" => capture_player_state,
        "switches"   => force_full_sw ? capture_switches_full : capture_switches_delta,
        "self_sw"    => capture_self_switches_delta,
        "events"     => capture_events_light
      }
    end

    def build_event_stream
      return nil unless $game_map
      events = capture_event_deltas
      sw_delta = capture_switches_delta
      self_sw_delta = capture_self_switches_delta
      return nil if events.empty? && sw_delta.empty? && self_sw_delta.empty?
      packet = {
        "type"       => "world_event_stream",
        "host_id"    => AnilLanRework.self_internal_id,
        "map_id"     => $game_map.map_id,
        "events"     => events
      }
      packet["sw"] = sw_delta unless sw_delta.empty?
      packet["self_sw"] = self_sw_delta unless self_sw_delta.empty?
      packet
    end

    def send_player_state
      return unless AnilLanRework.connected?
      payload = capture_player_state
      return unless payload
      AnilLanRework.connection.send_packet("player_state", payload)
    end

    def send_snapshot_if_host
      return unless AnilLanRework.host?
      payload = build_snapshot
      return unless payload
      AnilLanRework.connection.send_packet("world_snapshot", payload)
    end

    def send_event_stream_if_host
      return unless AnilLanRework.host?
      packet = build_event_stream
      return unless packet
      AnilLanRework.connection.send_packet("world_event_stream", packet)
    end

    def queue_snapshot(packet)
      @pending_snapshot = packet if packet.is_a?(Hash)
    end

    def queue_event_stream(packet)
      @pending_event_stream = packet if packet.is_a?(Hash)
    end

    def apply_pending_snapshot
      return unless @pending_snapshot
      packet = @pending_snapshot
      @pending_snapshot = nil
      apply_snapshot(packet)
    end

    def apply_pending_event_stream
      return unless @pending_event_stream
      packet = @pending_event_stream
      @pending_event_stream = nil
      apply_event_stream(packet)
    end

    def apply_snapshot(packet)
      return unless packet.is_a?(Hash)
      map_id = packet["map_id"].to_i
      return if map_id <= 0

      # Evitar que o Host adicione a si mesmo como peer ao receber o próprio snapshot (redundância)
      host_id = packet["host_id"].to_s
      if host_id != AnilLanRework.self_internal_id
        apply_host_state(packet["host_state"])
      end

      @host_reported_map_id = map_id
      @host_reported_map_frame = Graphics.frame_count rescue 0

      if !$game_map || $game_map.map_id != map_id
        @authoritative_map_id = nil
        return
      end

      @authoritative_map_id = map_id

      apply_switches(packet["switches"])
      apply_self_switches(packet["self_sw"])
      apply_events(packet["events"])
    end

    def apply_event_stream(packet)
      return unless packet.is_a?(Hash)
      map_id = packet["map_id"].to_i
      return if map_id <= 0
      @host_reported_map_id = map_id
      @host_reported_map_frame = Graphics.frame_count rescue 0
      return unless $game_map && $game_map.map_id == map_id
      @authoritative_map_id = map_id
      apply_switches(packet["sw"]) if packet["sw"]
      apply_self_switches(packet["self_sw"]) if packet["self_sw"]
      apply_event_motion(packet["events"])
    end

    def apply_host_state(hash)
      return unless hash.is_a?(Hash)
      host_id = hash["internal_id"].to_s
      host_id = AnilLanRework.connection&.host_id.to_s if host_id.empty?
      return if host_id.empty? || host_id == AnilLanRework.self_internal_id
      
      # Segurança extra: se já existir mas com ID diferente, remover antigo
      AnilLanRework.players.delete(host_id) if AnilLanRework.players[host_id] && AnilLanRework.players[host_id].internal_id != host_id
      
      peer = (AnilLanRework.players[host_id] ||= AnilLanRework::RemotePeer.new)
      peer.internal_id = host_id
      peer.apply_state_hash(hash)
      peer.update_from_packet(hash)
    rescue => e
      AnilLanRework.log("apply_host_state error #{e}")
    end

    def apply_switches(hash)
      return unless hash.is_a?(Hash)
      hash.each { |key, value| $game_switches[key.to_i] = value rescue nil }
      $game_map.need_refresh = true rescue nil
    end

    def apply_self_switches(hash)
      return unless hash.is_a?(Hash)
      hash.each do |key, value|
        parts = key.to_s.split("_")
        next unless parts.length == 3
        $game_self_switches[[parts[0].to_i, parts[1].to_i, parts[2]]] = value rescue nil
      end
      $game_map.need_refresh = true rescue nil
    end

    def build_remote_poke_rpg_event(id, state)
      event = RPG::Event.new(state["x"].to_i, state["y"].to_i)
      event.id = id
      event.name = "anil_remote_poke_#{id}"
      page = event.pages[0]
      page.graphic.character_name = state["char"].to_s
      page.graphic.character_hue = 0
      page.trigger = 2
      page.step_anime = true
      page.move_speed = 3
      page.move_frequency = 3
      page.move_type = 0
      if defined?(Compiler)
        Compiler::push_script(page.list, "AnilLanRework::WorldSync.start_remote_poke_battle(#{id})")
        Compiler::push_end(page.list)
      end
      event
    end

    def sync_remote_poke_sprite(event)
      return unless event
      return unless $scene.is_a?(Scene_Map)
      return unless $scene.respond_to?(:spritesets)
      spritesets = $scene.spritesets
      return unless spritesets
      spriteset = spritesets[$game_map.map_id] rescue nil
      spriteset ||= spritesets.values.find { |s| s.respond_to?(:map) && s.map == $game_map } rescue nil
      return unless spriteset
      return unless spriteset.respond_to?(:character_sprites)
      already_present = spriteset.character_sprites.any? { |sprite| sprite.character == event } rescue false
      return if already_present
      viewport = Spriteset_Map.viewport rescue nil
      return unless viewport
      spriteset.character_sprites.push(Sprite_Character.new(viewport, event))
    rescue => e
      AnilLanRework.log("sync_remote_poke_sprite error #{e}")
    end

    def create_remote_poke_event(id, state)
      return nil unless state.is_a?(Hash)
      pokemon = AnilLanRework::Serializer.deserialize_pokemon(state["pkmn"])
      return nil unless pokemon
      rpg_event = build_remote_poke_rpg_event(id, state)
      game_event = Game_PokeEvent.new($game_map.map_id, rpg_event, $game_map)
      game_event.id = id
      game_event.moveto(state["x"].to_i, state["y"].to_i)
      game_event.pokemon = pokemon
      game_event.instance_variable_set(:@anil_remote_poke_event, true)
      $game_map.events[id] = game_event
      game_event.calculate_bush_depth rescue nil
      sync_remote_poke_sprite(game_event)
      game_event
    rescue => e
      AnilLanRework.log("create_remote_poke_event error #{e}")
      nil
    end

    def remove_remote_poke_event(id)
      return unless $game_map && $game_map.events
      if $game_map.respond_to?(:removeThisEventfromMap)
        $game_map.removeThisEventfromMap(id)
      else
        $game_map.events.delete(id)
      end
    rescue => e
      AnilLanRework.log("remove_remote_poke_event error #{e}")
    end

    def remote_poke_event?(event)
      defined?(Game_PokeEvent) && event.is_a?(Game_PokeEvent) &&
        event.instance_variable_get(:@anil_remote_poke_event) == true
    end

    def request_remote_poke_battle(event)
      return unless event
      return unless AnilLanRework.connected?
      host_id = AnilLanRework.connection&.host_id.to_s
      return if host_id.empty?
      AnilLanRework.connection.send_packet("remote_poke_battle_request",
        "to_id"    => host_id,
        "map_id"   => $game_map.map_id,
        "event_id" => event.id
      )
    rescue => e
      AnilLanRework.log("request_remote_poke_battle error #{e}")
    end

    def start_remote_poke_battle(event_id)
      return false unless defined?(Game_PokeEvent)
      return false unless $game_map && $game_map.events
      event = $game_map.events[event_id.to_i]
      return false unless remote_poke_event?(event)
      pokemon = event.pokemon
      return false unless pokemon

      request_remote_poke_battle(event)
      remove_remote_poke_event(event.id)

      begin
        pbStoreTempForBattle() if defined?(pbStoreTempForBattle)
        if $PokemonEncounters && $PokemonEncounters.respond_to?(:encounter_type_on_tile)
          $game_temp.encounter_type = $PokemonEncounters.encounter_type_on_tile(event.x, event.y)
        end
        allowed = true
        allowed = pbCheckBattleAllowed() if defined?(pbCheckBattleAllowed)
        return false unless allowed
        $PokemonGlobal.battlingSpawnedPokemon = true if defined?($PokemonGlobal)
        pbSingleOrDoubleWildBattle($game_map.map_id, event.x, event.y, pokemon)
        true
      ensure
        $PokemonGlobal.battlingSpawnedPokemon = false if defined?($PokemonGlobal)
        pbResetTempAfterBattle() if defined?(pbResetTempAfterBattle)
      end
    rescue => e
      AnilLanRework.log("start_remote_poke_battle error #{e}")
      false
    end

    def handle_remote_poke_battle_request(packet)
      return unless AnilLanRework.host?
      return unless packet.is_a?(Hash)
      map_id = packet["map_id"].to_i
      event_id = packet["event_id"].to_i
      return if map_id <= 0 || event_id <= 0
      return unless $game_map && $game_map.map_id == map_id
      event = $game_map.events[event_id]
      return unless defined?(Game_PokeEvent) && event.is_a?(Game_PokeEvent)
      remove_remote_poke_event(event_id)
      send_snapshot_if_host
    rescue => e
      AnilLanRework.log("handle_remote_poke_battle_request error #{e}")
    end

    def apply_events(hash)
      return unless hash.is_a?(Hash)
      
      # Remover eventos dinâmicos (VOE) que não estão no snapshot do Host
      if defined?(Game_PokeEvent) && !AnilLanRework.host? && remote_spawn_authority_active?($game_map.map_id)
        $game_map.events.each do |id, event|
          if event.is_a?(Game_PokeEvent) && !hash.key?(id.to_s)
            $game_map.removeThisEventfromMap(id) rescue $game_map.events.delete(id)
          end
        end
      end

      hash.each do |event_id, state|
        id = event_id.to_i
        event = $game_map.events[id]
        
        # Criar Game_PokeEvent se faltar no Cliente
        if !event && state["is_poke"] && defined?(Game_PokeEvent) && !AnilLanRework.host?
          event = create_remote_poke_event(id, state)
        end

        next unless event && state.is_a?(Hash)
        if state["is_poke"] && remote_poke_event?(event) && state["pkmn"]
          event.pokemon = AnilLanRework::Serializer.deserialize_pokemon(state["pkmn"], event.pokemon) || event.pokemon
          sync_remote_poke_sprite(event)
        end

        already_synced = event.instance_variable_get(:@anil_remote_sync_initialized)
        event.instance_variable_set(:@anil_remote_sync, true)
        event.instance_variable_set(:@anil_remote_target_x, state["x"].to_i)
        event.instance_variable_set(:@anil_remote_target_y, state["y"].to_i)
        event.instance_variable_set(:@anil_remote_target_real_x, state["real_x"].to_i)
        event.instance_variable_set(:@anil_remote_target_real_y, state["real_y"].to_i)
        event.instance_variable_set(:@anil_remote_target_dir, state["dir"].to_i)
        event.instance_variable_set(:@anil_remote_target_pattern, state["pattern"].to_i)
        event.instance_variable_set(:@anil_remote_target_char, state["char"].to_s)
        event.instance_variable_set(:@anil_remote_target_page, state["page"].to_i) if state.key?("page")

        if state.key?("through")
          event.through = state["through"].to_i == 1
        end

        if state.key?("page") && event.instance_variable_get(:@page_index).to_i != state["page"].to_i
          $game_map.need_refresh = true rescue nil
        end

        unless already_synced
          event.instance_variable_set(:@x, state["x"].to_i)
          event.instance_variable_set(:@y, state["y"].to_i)
          event.instance_variable_set(:@real_x, state["real_x"].to_i)
          event.instance_variable_set(:@real_y, state["real_y"].to_i)
          event.direction = state["dir"].to_i
          event.pattern = state["pattern"].to_i
          event.character_name = state["char"].to_s
          event.calculate_bush_depth rescue nil
          event.instance_variable_set(:@anil_remote_sync_initialized, true)
        end

        event.instance_variable_set(:@wait_count, 0)
        event.instance_variable_set(:@stop_count, 0)
      end
    end

    def apply_event_motion(hash)
      return unless hash.is_a?(Hash)
      hash.each do |event_id, state|
        id = event_id.to_i
        event = $game_map.events[id]
        next unless event && state.is_a?(Hash)
        event.instance_variable_set(:@anil_remote_sync, true)
        event.instance_variable_set(:@anil_remote_target_x, state["x"].to_i)
        event.instance_variable_set(:@anil_remote_target_y, state["y"].to_i)
        event.instance_variable_set(:@anil_remote_target_real_x, state["real_x"].to_i)
        event.instance_variable_set(:@anil_remote_target_real_y, state["real_y"].to_i)
        event.instance_variable_set(:@anil_remote_target_dir, state["dir"].to_i)
        event.instance_variable_set(:@anil_remote_target_pattern, state["pattern"].to_i)
        event.instance_variable_set(:@anil_remote_target_char, state["char"].to_s)
        event.instance_variable_set(:@anil_remote_target_page, state["page"].to_i) if state.key?("page")
        event.through = state["through"].to_i == 1 if state.key?("through")
        if state.key?("page") && event.instance_variable_get(:@page_index).to_i != state["page"].to_i
          $game_map.need_refresh = true rescue nil
        end
        unless event.instance_variable_get(:@anil_remote_sync_initialized)
          event.instance_variable_set(:@x, state["x"].to_i)
          event.instance_variable_set(:@y, state["y"].to_i)
          event.instance_variable_set(:@real_x, state["real_x"].to_i)
          event.instance_variable_set(:@real_y, state["real_y"].to_i)
          event.direction = state["dir"].to_i
          event.pattern = state["pattern"].to_i
          event.character_name = state["char"].to_s
          event.calculate_bush_depth rescue nil
          event.instance_variable_set(:@anil_remote_sync_initialized, true)
        end
      end
    end

    def interpolate_event!(event)
      return unless event
      return unless event.instance_variable_get(:@anil_remote_sync)
      target_real_x = event.instance_variable_get(:@anil_remote_target_real_x)
      target_real_y = event.instance_variable_get(:@anil_remote_target_real_y)
      return if target_real_x.nil? || target_real_y.nil?

      real_res_x = (Game_Map::REAL_RES_X rescue 128)
      real_res_y = (Game_Map::REAL_RES_Y rescue 128)
      current_real_x = event.real_x.to_i
      current_real_y = event.real_y.to_i
      dx = target_real_x.to_i - current_real_x
      dy = target_real_y.to_i - current_real_y
      dist = [dx.abs, dy.abs].max

      event.direction = event.instance_variable_get(:@anil_remote_target_dir).to_i
      event.pattern = event.instance_variable_get(:@anil_remote_target_pattern).to_i
      event.character_name = event.instance_variable_get(:@anil_remote_target_char).to_s

      return if dist == 0

      threshold_px = EVENT_TELEPORT_THRESHOLD * [real_res_x, real_res_y].max
      if dist > threshold_px
        event.instance_variable_set(:@real_x, target_real_x.to_i)
        event.instance_variable_set(:@real_y, target_real_y.to_i)
        event.instance_variable_set(:@x, target_real_x.to_i / real_res_x)
        event.instance_variable_set(:@y, target_real_y.to_i / real_res_y)
        event.calculate_bush_depth rescue nil
        return
      end

      step_x = [dx.abs, EVENT_INTERP_SPEED_X].min
      step_y = [dy.abs, EVENT_INTERP_SPEED_Y].min
      current_real_x += (dx > 0 ? step_x : -step_x)
      current_real_y += (dy > 0 ? step_y : -step_y)

      event.instance_variable_set(:@real_x, current_real_x)
      event.instance_variable_set(:@real_y, current_real_y)
      event.instance_variable_set(:@x, current_real_x / real_res_x)
      event.instance_variable_set(:@y, current_real_y / real_res_y)
      event.calculate_bush_depth rescue nil
    rescue => e
      AnilLanRework.log("interpolate_event error #{e.class}: #{e.message}")
    end

    def authoritative_for?(map_id)
      !AnilLanRework.host? && @authoritative_map_id.to_i == map_id.to_i
    end

    def host_reported_same_map_recent?(map_id, max_age_frames = 180)
      return false if AnilLanRework.host?
      return false if map_id.to_i <= 0
      return false unless @host_reported_map_id.to_i == map_id.to_i
      current_frame = Graphics.frame_count rescue 0
      (current_frame - @host_reported_map_frame.to_i) <= max_age_frames.to_i
    rescue
      false
    end

    def authoritative_host_peer
      host_id = AnilLanRework.connection&.host_id.to_s
      return nil if host_id.empty?
      AnilLanRework.players[host_id]
    rescue
      nil
    end

    def remote_spawn_authority_active?(map_id)
      current_frame = Graphics.frame_count
      if @spawn_authority_cache_frame == current_frame
        return @spawn_authority_cache.fetch(map_id.to_i, false)
      end
      @spawn_authority_cache = {}
      @spawn_authority_cache_frame = current_frame
      return false unless authoritative_for?(map_id)
      peer = authoritative_host_peer
      return false unless peer
      return false unless peer.map_id.to_i == map_id.to_i
      dx = (peer.x.to_i - $game_player.x.to_i).abs
      dy = (peer.y.to_i - $game_player.y.to_i).abs
      result = [dx, dy].max <= AnilLanRework::REMOTE_SPAWN_AUTHORITY_DISTANCE
      @spawn_authority_cache[map_id.to_i] = result
      result
    rescue
      false
    end

    def input_locked?
      false
    end

    def hide_peer_sprite?(peer)
      false
    end
  end
end

module AnilLanRework
  module BattleSync
    Context = Struct.new(:battle_id, :mode, :client_index, :partner_id, :seed, :rng, :rules, :foe_party, :local_party_blob, :local_party_order, :pending_turns, :pending_switches, :pending_actions, :pending_foe_actions, :pending_foe_turns, :pending_hp_events, :pending_status_events, :pending_called_moves, :pending_capture_results, :pending_text_steps, :pending_text_states, :local_text_step, :remote_text_step, :remote_text_packets, :remote_text_states, :battle, :pending_party_refresh, :outbound_party_sync, :pending_forced_switches, :pending_turn_hashes)

    @active_context = nil
    @pending_invite = nil
    @pending_start = nil
    @outgoing_invites = {}
    @pending_coop_invite = nil
    @pending_coop_start = nil
    @battle_responses = {}
    @buffered_actions = {}
    @buffered_foe_actions = {}
    @buffered_foe_turns = {}
    @buffered_hp_events = {}
    @buffered_status_events = {}
    @buffered_called_moves = {}
    @buffered_capture_results = {}
    @buffered_text_steps = {}
    @buffered_text_states = {}
    @buffered_turns = {}
    @buffered_switches = {}
    @buffered_forced_switches = {}
    @buffered_turn_hashes = {}
    @buffered_manual_locks = {}
    @buffered_phase_sync = {}
    @pvp_party_backup = nil
    @pvp_party_backup_battle_id = nil

    class << self
      attr_accessor :active_context
      attr_accessor :pending_invite
      attr_accessor :pending_start
      attr_accessor :outgoing_invites
      attr_accessor :pending_coop_invite
      attr_accessor :pending_coop_start
    end

    module_function

    def build_battle_id(prefix)
      "#{prefix}-#{AnilLanRework.self_internal_id}-#{Graphics.frame_count}"
    end

    def activate_context(battle_id:, mode:, client_index:, partner_id:, seed:, rules:, foe_party: nil, local_party_blob: nil, local_party_order: nil)
      ctx = Context.new
      ctx.battle_id = battle_id.to_s
      ctx.mode = mode.to_sym
      ctx.client_index = client_index.to_i
      ctx.partner_id = partner_id.to_s
      ctx.seed = seed.to_i
      ctx.rng = AnilLanRework::RNG::BattleRNG.new(seed.to_i)
      ctx.rules = rules || {}
      ctx.foe_party = foe_party
      ctx.local_party_blob = Array(local_party_blob)
      ctx.local_party_order = sanitize_party_order(local_party_order || normalize_duel_rules(ctx.rules)["local_party_order"])
      ctx.pending_turns = (@buffered_turns.delete(ctx.battle_id) || [])
      ctx.pending_switches = (@buffered_switches.delete(ctx.battle_id) || [])
      ctx.pending_actions = (@buffered_actions.delete(ctx.battle_id) || [])
      ctx.pending_foe_actions = (@buffered_foe_actions.delete(ctx.battle_id) || [])
      ctx.pending_foe_turns = (@buffered_foe_turns.delete(ctx.battle_id) || [])
      ctx.pending_hp_events = (@buffered_hp_events.delete(ctx.battle_id) || [])
      ctx.pending_status_events = (@buffered_status_events.delete(ctx.battle_id) || [])
      ctx.pending_called_moves = (@buffered_called_moves.delete(ctx.battle_id) || [])
      ctx.pending_capture_results = (@buffered_capture_results.delete(ctx.battle_id) || [])
      ctx.pending_text_steps = (@buffered_text_steps.delete(ctx.battle_id) || [])
      ctx.pending_text_states = (@buffered_text_states.delete(ctx.battle_id) || [])
      ctx.pending_forced_switches = (@buffered_forced_switches.delete(ctx.battle_id) || [])
      ctx.pending_turn_hashes = (@buffered_turn_hashes.delete(ctx.battle_id) || [])
      ctx.local_text_step = 0
      ctx.remote_text_step = 0
      ctx.remote_text_packets = {}
      ctx.remote_text_states = {}
      ctx.battle = nil
      ctx.pending_party_refresh = false
      ctx.outbound_party_sync = nil
      ctx.instance_variable_set(:@anil_manual_lock_depth, 0)
      ctx.instance_variable_set(:@anil_remote_manual_lock, false)
      ctx.instance_variable_set(:@anil_remote_manual_reason, nil)
      ctx.instance_variable_set(:@anil_remote_manual_unlock_required, false)
      ctx.instance_variable_set(:@anil_pending_phase_sync, (@buffered_phase_sync.delete(ctx.battle_id) || []))
      ctx.instance_variable_set(:@anil_command_ready_turn, nil)
      buffered_manual_lock = @buffered_manual_locks.delete(ctx.battle_id)
      apply_remote_manual_lock_packet(buffered_manual_lock, ctx) if buffered_manual_lock
      consume_remote_text_steps(ctx)
      consume_remote_text_states(ctx)
      @active_context = ctx
    end

    def clear_context
      restore_local_pvp_party!("clear_context")
      @active_context = nil
      sanitize_injected_partner_state!("clear_context")
    end

    def sanitize_injected_partner_state!(reason = nil)
      return unless @partner_injected
      return if @active_context && @active_context.mode == :coop
      return if $game_temp&.in_battle
      AnilLanRework.log("remove stale injected partner reason=#{reason}") if reason
      remove_partner
    rescue => e
      AnilLanRework.log("sanitize_injected_partner_state error #{e.class}: #{e.message}")
      @partner_injected = false
    end

    def remote_partner_name
      return "o outro jogador" unless @active_context
      peer = AnilLanRework.players[@active_context.partner_id.to_s]
      name = peer&.name.to_s
      return name unless name.empty?
      partner_id = @active_context.partner_id.to_s
      return partner_id unless partner_id.empty?
      "o outro jogador"
    rescue
      "o outro jogador"
    end

    def build_wait_window(waiting_text)
      return [nil, nil] if waiting_text.to_s.empty?
      viewport = Viewport.new(0, 0, Graphics.width, Graphics.height)
      viewport.z = 99_999
      window = Window_UnformattedTextPokemon.newWithSize(waiting_text, 0, 0, Graphics.width, 64, viewport)
      window.y = (Graphics.height - window.height) / 2
      [viewport, window]
    rescue
      [nil, nil]
    end

    def dispose_wait_window(viewport, window)
      window.dispose rescue nil
      viewport.dispose rescue nil
    end

    def manual_lock_supported?(ctx = nil)
      ctx ||= @active_context
      ctx && [:pvp, :coop].include?(ctx.mode) && AnilLanRework.connected?
    rescue
      false
    end

    def local_manual_lock?(ctx = nil)
      ctx ||= @active_context
      return false unless ctx
      ctx.instance_variable_get(:@anil_manual_lock_depth).to_i > 0
    rescue
      false
    end

    def remote_manual_lock?(ctx = nil)
      ctx ||= @active_context
      return false unless ctx
      ctx.instance_variable_get(:@anil_remote_manual_lock) == true
    rescue
      false
    end

    def manual_wait_text(reason = nil)
      ctx = @active_context
      reason = reason.to_s
      if reason.empty? && ctx
        reason = ctx.instance_variable_get(:@anil_remote_manual_reason).to_s
      end
      case reason
      when "exp_phase"
        "Aguardando parceiro terminar a experiencia..."
      when "level_up"
        "Aguardando parceiro terminar o level up..."
      when "learn_move"
        "Aguardando parceiro escolher o golpe..."
      when "confirm_message"
        "Aguardando resposta do parceiro..."
      when "evolution"
        "Aguardando parceiro terminar a evolucao..."
      else
        "Aguardando parceiro..."
      end
    end

    def apply_remote_manual_lock_packet(packet, ctx = nil)
      return unless packet.is_a?(Hash)
      ctx ||= @active_context
      return unless ctx
      locked = packet["locked"] == true
      ctx.instance_variable_set(:@anil_remote_manual_lock, locked)
      ctx.instance_variable_set(:@anil_remote_manual_unlock_required, true) if locked
      reason = packet["reason"].to_s
      reason = nil if reason.empty?
      ctx.instance_variable_set(:@anil_remote_manual_reason, reason)
      AnilLanRework.log(
        "battle manual lock recv battle_id=#{ctx.battle_id} locked=#{locked} reason=#{reason || 'none'} unlock_required=#{ctx.instance_variable_get(:@anil_remote_manual_unlock_required) == true}"
      )
    rescue => e
      AnilLanRework.log("battle manual lock apply error #{e.class}: #{e.message}")
    end

    def send_manual_lock_state(locked, reason = nil)
      ctx = @active_context
      return unless manual_lock_supported?(ctx)
      payload = {
        "to_id"     => ctx.partner_id,
        "battle_id" => ctx.battle_id,
        "locked"    => locked ? true : false
      }
      payload["reason"] = reason.to_s if reason
      AnilLanRework.connection.send_packet("battle_manual_lock", payload)
      send_phase_sync("manual_unlock_done", "ready", "reason" => reason.to_s) if !locked
      AnilLanRework.log(
        "battle manual lock send battle_id=#{ctx.battle_id} locked=#{locked ? true : false} reason=#{reason || 'none'}"
      )
    rescue => e
      AnilLanRework.log("battle manual lock send error #{e.class}: #{e.message}")
    end

    def current_party_sync_snapshot(ctx = nil)
      ctx ||= @active_context
      return [] unless ctx && [:pvp, :coop].include?(ctx.mode)
      local_party = if ctx.mode == :pvp
        active_pvp_party(ctx)
      else
        $player.party
      end
      AnilLanRework::Serializer.serialize_party(local_party)
    rescue => e
      AnilLanRework.log("current_party_sync_snapshot error #{e.class}: #{e.message}")
      []
    end

    def queue_outbound_party_sync_if_changed(before_snapshot, reason = nil, ctx = nil)
      ctx ||= @active_context
      return false unless ctx && [:pvp, :coop].include?(ctx.mode)
      after_snapshot = current_party_sync_snapshot(ctx)
      return false if before_snapshot == after_snapshot
      queue_outbound_party_sync
      AnilLanRework.log(
        "manual lock party sync queued battle_id=#{ctx.battle_id} reason=#{reason || 'none'} size=#{Array(after_snapshot).length}"
      )
      true
    rescue => e
      AnilLanRework.log("queue_outbound_party_sync_if_changed error #{e.class}: #{e.message}")
      false
    end

    def begin_manual_lock(reason = nil, ctx = nil)
      ctx ||= @active_context
      return nil unless manual_lock_supported?(ctx)
      before_snapshot = current_party_sync_snapshot(ctx)
      depth = ctx.instance_variable_get(:@anil_manual_lock_depth).to_i + 1
      ctx.instance_variable_set(:@anil_manual_lock_depth, depth)
      send_manual_lock_state(true, reason) if depth == 1
      before_snapshot
    rescue => e
      AnilLanRework.log("begin_manual_lock error #{e.class}: #{e.message}")
      nil
    end

    def end_manual_lock(reason = nil, before_snapshot = nil, ctx = nil)
      ctx ||= @active_context
      return unless manual_lock_supported?(ctx)
      depth = [ctx.instance_variable_get(:@anil_manual_lock_depth).to_i - 1, 0].max
      ctx.instance_variable_set(:@anil_manual_lock_depth, depth)
      if depth == 0
        queue_outbound_party_sync_if_changed(before_snapshot, reason, ctx)
        send_manual_lock_state(false, reason)
      end
    rescue => e
      AnilLanRework.log("end_manual_lock error #{e.class}: #{e.message}")
    end

    def with_manual_lock(reason = nil)
      ctx = @active_context
      return yield unless manual_lock_supported?(ctx)
      before_snapshot = begin_manual_lock(reason, ctx)
      with_battle_wait { yield }
    ensure
      end_manual_lock(reason, before_snapshot, ctx) if manual_lock_supported?(ctx)
    end

    def wait_for_remote_manual_lock(waiting_text = nil, timeout = AnilLanRework::TURN_TIMEOUT)
      ctx = @active_context
      return false unless manual_lock_supported?(ctx)
      return false if local_manual_lock?(ctx)
      pump_network
      return false unless remote_manual_lock?(ctx)
      viewport, window = build_wait_window(waiting_text || manual_wait_text)
      started = Time.now.to_f
      with_battle_wait do
        loop do
          pump_network
          break unless remote_manual_lock?(ctx)
          break unless AnilLanRework.connected?
          break if timeout && timeout > 0 && (Time.now.to_f - started) >= timeout
          Graphics.update rescue nil
          Input.update rescue nil
          window.update rescue nil
        end
      end
      remote_manual_lock?(ctx)
    ensure
      dispose_wait_window(viewport, window)
    end

    def wait_text_for_remote_turn
      AnilLanRework.ui_format("Aguardando {1} escolher...", remote_partner_name)
    end

    def wait_text_for_remote_switch
      AnilLanRework.ui_format("Aguardando {1} trocar...", remote_partner_name)
    end

    def send_phase_sync(phase, state = "ready", extra = {})
      ctx = @active_context
      return unless ctx && [:pvp, :coop].include?(ctx.mode) && AnilLanRework.connected?
      payload = {
        "to_id"     => ctx.partner_id,
        "battle_id" => ctx.battle_id,
        "phase"     => phase.to_s,
        "state"     => state.to_s
      }
      extra.each { |key, value| payload[key.to_s] = value } if extra.is_a?(Hash)
      AnilLanRework.connection.send_packet("battle_phase_sync", payload)
      AnilLanRework.log(
        "battle phase sync send battle_id=#{ctx.battle_id} phase=#{phase} state=#{state} extra=#{extra.inspect}"
      )
    rescue => e
      AnilLanRework.log("battle phase sync send error #{e.class}: #{e.message}")
    end

    def queue_remote_phase_sync(packet)
      return unless packet.is_a?(Hash)
      battle_id = packet["battle_id"].to_s
      if packet["phase"].to_s == "manual_unlock_done" && @active_context && @active_context.battle_id == battle_id
        @active_context.instance_variable_set(:@anil_remote_manual_unlock_required, false)
      end
      AnilLanRework.log(
        "battle phase sync recv battle_id=#{battle_id} phase=#{packet['phase']} state=#{packet['state']} turn=#{packet['turn'].inspect} unlock_required=#{@active_context && @active_context.battle_id == battle_id ? (@active_context.instance_variable_get(:@anil_remote_manual_unlock_required) == true) : 'buffered'}"
      )
      if @active_context && @active_context.battle_id == battle_id
        pending = @active_context.instance_variable_get(:@anil_pending_phase_sync) || []
        pending << packet
        @active_context.instance_variable_set(:@anil_pending_phase_sync, pending)
      else
        (@buffered_phase_sync[battle_id] ||= []) << packet
      end
    rescue => e
      AnilLanRework.log("battle phase sync queue error #{e.class}: #{e.message}")
    end

    def next_remote_phase_sync(phase = nil, state = nil, turn = nil, ctx = nil)
      ctx ||= @active_context
      return nil unless ctx
      pending = ctx.instance_variable_get(:@anil_pending_phase_sync) || []
      index = pending.index do |packet|
        next false unless packet.is_a?(Hash)
        next false if phase && packet["phase"].to_s != phase.to_s
        next false if state && packet["state"].to_s != state.to_s
        next false if !turn.nil? && packet["turn"].to_i != turn.to_i
        true
      end
      index ? pending.delete_at(index) : nil
    rescue
      nil
    end

    def sync_coop_command_phase_ready(battle, timeout = AnilLanRework::TURN_TIMEOUT)
      ctx = @active_context
      return true unless ctx && ctx.mode == :coop && AnilLanRework.connected? && battle
      return false if local_manual_lock?(ctx)
      turn = battle.turnCount.to_i rescue 0
      synced_turn = ctx.instance_variable_get(:@anil_command_ready_turn)
      return true if synced_turn.to_i == turn && !synced_turn.nil?
      needs_remote_unlock = ctx.instance_variable_get(:@anil_remote_manual_unlock_required) == true
      if remote_manual_lock?(ctx) || needs_remote_unlock
        wait_text = "Aguardando parceiro terminar..."
        unlock_viewport, unlock_window = build_wait_window(wait_text)
        started = Time.now.to_f
        with_battle_wait do
          loop do
            pump_network
            if next_remote_phase_sync("manual_unlock_done", "ready", nil, ctx)
              ctx.instance_variable_set(:@anil_remote_manual_unlock_required, false)
              break
            end
            break unless AnilLanRework.connected?
            if remote_manual_lock?(ctx)
              started = Time.now.to_f
              unlock_window.text = manual_wait_text if unlock_window
            elsif unlock_window && unlock_window.text.to_s != wait_text
              unlock_window.text = wait_text
            end
            if timeout && timeout > 0 && (Time.now.to_f - started) >= timeout.to_f
              AnilLanRework.log(
                "battle phase sync manual unlock timeout battle_id=#{ctx.battle_id} turn=#{turn} remote_lock=#{remote_manual_lock?(ctx)} unlock_required=#{ctx.instance_variable_get(:@anil_remote_manual_unlock_required) == true}"
              )
              return false
            end
            Graphics.update rescue nil
            Input.update rescue nil
            unlock_window.update rescue nil
          end
        end
        dispose_wait_window(unlock_viewport, unlock_window)
      end
      send_phase_sync("command_ready", "ready", "turn" => turn)
      ready_viewport, ready_window = build_wait_window(wait_text_for_remote_turn)
      started = Time.now.to_f
      with_battle_wait do
        loop do
          pump_network
          packet = next_remote_phase_sync("command_ready", "ready", turn, ctx)
          if packet
            ctx.instance_variable_set(:@anil_command_ready_turn, turn)
            return true
          end
          return false unless AnilLanRework.connected?
          if remote_manual_lock?(ctx)
            started = Time.now.to_f
            ready_window.text = manual_wait_text if ready_window
          elsif ready_window && ready_window.text.to_s != wait_text_for_remote_turn.to_s
            ready_window.text = wait_text_for_remote_turn
          end
          return false if timeout && timeout > 0 && (Time.now.to_f - started) >= timeout.to_f
          Graphics.update rescue nil
          Input.update rescue nil
          ready_window.update rescue nil
        end
      end
    ensure
      dispose_wait_window(ready_viewport, ready_window)
    end

    def wait_text_for_turn_hash
      _INTL("Verificando sincronizacao do turno...")
    end

    def pump_network
      return unless AnilLanRework.connected?
      AnilLanRework.connection.tick
      AnilLanRework.connection.drain { |packet| AnilLanRework::Router.route_packet(packet) }
      consume_remote_text_steps
      consume_remote_text_states
      flush_remote_status_events
    end

    def normalize_duel_rules(rules)
      out = {}
      return out unless rules.is_a?(Hash)
      rules.each { |key, value| out[key.to_s] = value }
      out
    end

    def sanitize_party_order(order, source_party = nil)
      source_party = Array(source_party)
      source_party = Array($player&.party) if source_party.empty?
      max_index = source_party.length - 1
      Array(order).map { |index| index.to_i }.select { |index| index >= 0 && index <= max_index }.uniq
    end

    def party_from_order(order, source_party = nil)
      source_party = Array(source_party)
      source_party = Array($player&.party) if source_party.empty?
      sanitize_party_order(order, source_party).map { |index| source_party[index] }.compact
    end

    def party_order_from_party(party, source_party = nil)
      source_party = Array(source_party)
      source_party = Array($player&.party) if source_party.empty?
      used = []
      Array(party).each_with_object([]) do |pkmn, order|
        index = source_party.each_index.find { |i| !used.include?(i) && source_party[i].equal?(pkmn) }
        if index.nil?
          target_blob = AnilLanRework::Serializer.serialize_pokemon(pkmn)
          index = source_party.each_index.find do |i|
            next false if used.include?(i)
            AnilLanRework::Serializer.serialize_pokemon(source_party[i]) == target_blob
          end
        end
        next if index.nil?
        used << index
        order << index
      end
    rescue
      []
    end

    def party_from_blob(blob, source_party = nil)
      source_party = Array(source_party)
      source_party = Array($player&.party) if source_party.empty?
      used = []
      Array(blob).each_with_object([]) do |pkmn_blob, party|
        index = source_party.each_index.find do |i|
          next false if used.include?(i)
          AnilLanRework::Serializer.serialize_pokemon(source_party[i]) == pkmn_blob
        end
        next if index.nil?
        used << index
        party << source_party[index]
      end
    rescue
      []
    end

    def party_species_names(party)
      Array(party).map do |pkmn|
        next nil unless pkmn
        begin
          if pkmn.respond_to?(:speciesName) && !pkmn.speciesName.to_s.empty?
            pkmn.speciesName.to_s
          elsif pkmn.respond_to?(:name) && !pkmn.name.to_s.empty?
            pkmn.name.to_s
          elsif pkmn.respond_to?(:species)
            pkmn.species.to_s
          end
        rescue
          nil
        end
      end.compact
    end

    def selected_pvp_party(ctx)
      return [] unless ctx && ctx.mode == :pvp
      selected = party_from_order(ctx.local_party_order)
      selected = party_from_blob(ctx.local_party_blob) if selected.empty?
      selected = AnilLanRework::Serializer.deserialize_party(ctx.local_party_blob) if selected.empty?
      if selected.empty? && custom_duel_rules?(ctx.rules)
        selected = party_from_order(normalize_duel_rules(ctx.rules)["local_party_order"])
      end
      selected
    rescue
      []
    end

    def active_pvp_party(ctx)
      selected = selected_pvp_party(ctx)
      return selected unless selected.empty?
      battle = ctx&.battle
      return [] unless battle
      idx_start, idx_end = battle.pbTeamIndexRangeFromBattlerIndex(0)
      Array(battle.pbParty(0))[idx_start...idx_end].compact
    rescue
      []
    end

    def pvp_party_index_allowed?(battle, idx_battler, idx_party)
      return false unless battle
      idx_party = idx_party.to_i
      idx_start, idx_end = battle.pbTeamIndexRangeFromBattlerIndex(idx_battler)
      idx_party >= idx_start && idx_party < idx_end
    rescue
      false
    end

    def duel_size_for_style(style)
      case style.to_s.downcase
      when "double", "2v2" then 2
      when "triple", "3v3" then 3
      else 1
      end
    end

    def duel_style_from_rules(rules, size = nil)
      normalized = normalize_duel_rules(rules)
      style = normalized["style"].to_s.downcase
      style = case size.to_i
              when 2 then "double"
              when 3 then "triple"
              else "single"
              end if style.empty?
      case style
      when "double", "2v2" then "double"
      when "triple", "3v3" then "triple"
      else "single"
      end
    end

    def duel_style_label(style)
      case duel_style_from_rules({ "style" => style })
      when "double" then "Batalha Dupla"
      when "triple" then "Batalha Tripla"
      else "Batalha Individual"
      end
    end

    def custom_duel_rules?(rules)
      normalized = normalize_duel_rules(rules)
      normalized["custom_pvp"] == true || normalized["custom_pvp"].to_s.downcase == "true"
    end

    def public_duel_rules(rules)
      sanitized = normalize_duel_rules(rules)
      sanitized.delete("local_party_order")
      sanitized
    end

    def build_preview_trainer(trainer_name)
      trainer_type = begin
        if defined?($player) && $player && $player.respond_to?(:online_trainer_type) && $player.online_trainer_type
          $player.online_trainer_type
        else
          GameData::TrainerType.keys.first
        end
      rescue
        GameData::TrainerType.keys.first
      end
      name = trainer_name.to_s.strip
      name = "Rival" if name.empty?
      begin
        NPCTrainer.new(name, trainer_type)
      rescue
        Trainer.new(name, trainer_type)
      end
    end

    def wait_for_party(peer, timeout = 1.0)
      return true if peer.party_blob && !peer.party_blob.empty?
      return false unless AnilLanRework.connected?
      AnilLanRework.connection.send_packet("party_request", "to_id" => peer.internal_id)
      start = Time.now.to_f
      while Time.now.to_f - start < timeout
        AnilLanRework::BattleSync.pump_network rescue nil
        return true if peer.party_blob && !peer.party_blob.empty?
        Graphics.update rescue nil
        sleep(0.01)
      end
      false
    end

    def build_custom_duel_online_rules(style, team_size = nil)
      rules = PokemonOnlineRules.new
      exact_team_size = team_size.to_i
      if exact_team_size > 0
        rules.setNumberRange(exact_team_size, exact_team_size)
      else
        rules.setNumberRange(1, 6)
      end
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

    def choose_custom_duel_party(style:, opponent_name:, opponent_party:, team_size: nil)
      battle_rules = build_custom_duel_online_rules(style, team_size)
      local_party = Array($player&.party)
      return nil if local_party.empty?
      unless battle_rules.ruleset.hasRegistrableTeam?(local_party)
        pbMessage(_INTL("Nao tens uma equipe Pokemon valida para esse PvP.")) rescue nil
        return nil
      end
      foe_party = Array(opponent_party)
      if battle_rules.team_preview? && !foe_party.empty?
        CableClub_Scene.new.pbTeamPreview(build_preview_trainer(opponent_name), foe_party, battle_rules.team_preview)
      end
      team_order = CableClub.choose_team(battle_rules.ruleset)
      return nil if !team_order || team_order.empty?
      selected_party = party_from_order(team_order, local_party)
      return nil if selected_party.empty?
      [team_order, selected_party]
    end

    def prompt_custom_duel_response_sized(rules, opponent_name, opponent_party, max_size)
      normalized = normalize_duel_rules(rules)
      selection = choose_custom_duel_party_sized(
        style: normalized["style"],
        opponent_name: opponent_name,
        opponent_party: opponent_party,
        max_size: max_size
      )
      return nil unless selection
      order, local_party = selection
      normalized["local_party_order"] = order
      [normalized, local_party]
    end

    def choose_custom_duel_party_sized(style:, opponent_name:, opponent_party:, max_size: 6)
      battle_rules = build_custom_duel_online_rules_sized(style, max_size)
      local_party = Array($player&.party)
      return nil if local_party.empty?
      unless battle_rules.ruleset.hasRegistrableTeam?(local_party)
        pbMessage(_INTL("Nao tens uma equipe Pokemon valida para esse PvP.")) rescue nil
        return nil
      end
      foe_party = Array(opponent_party)
      if battle_rules.team_preview? && !foe_party.empty?
        CableClub_Scene.new.pbTeamPreview(build_preview_trainer(opponent_name), foe_party, battle_rules.team_preview)
      end
      team_order = CableClub.choose_team(battle_rules.ruleset)
      return nil if !team_order || team_order.empty?
      selected_party = party_from_order(team_order, local_party)
      return nil if selected_party.empty?
      [team_order, selected_party]
    end

    def build_custom_duel_online_rules_sized(style, max_size)
      n = [[max_size.to_i, 1].max, 6].min
      rules = PokemonOnlineRules.new
      rules.setNumberRange(n, n)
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

    def prompt_custom_duel_style
      commands = [_INTL("Batalha Individual"), _INTL("Batalha Dupla"), _INTL("Cancelar")]
      command = pbMessage(_INTL("Escolhe o formato do PvP customizado."), commands, commands.length)
      return nil if command < 0 || command >= commands.length - 1
      case command
      when 1 then "double"
      else "single"
      end
    end

    def prompt_custom_duel_setup(peer)
      style = prompt_custom_duel_style
      return nil unless style
      wait_for_party(peer, 0.8)
      selection = choose_custom_duel_party(
        style: style,
        opponent_name: peer&.name.to_s,
        opponent_party: AnilLanRework::Serializer.deserialize_party(peer&.party_blob)
      )
      return nil unless selection
      order, local_party = selection
      [
        {
          "style"            => style,
          "custom_pvp"       => true,
          "selected_party_size" => local_party.length,
          "local_party_order" => order
        },
        local_party
      ]
    end

    def prompt_custom_duel_response(rules, opponent_name, opponent_party, team_size: nil)
      normalized = normalize_duel_rules(rules)
      selection = choose_custom_duel_party(
        style: normalized["style"],
        opponent_name: opponent_name,
        opponent_party: opponent_party,
        team_size: team_size
      )
      return nil unless selection
      order, local_party = selection
      normalized["selected_party_size"] = local_party.length
      normalized["local_party_order"] = order
      [normalized, local_party]
    end

    def duel_invite_message(sender_name, size, rules)
      normalized = normalize_duel_rules(rules)
      if custom_duel_rules?(normalized)
        battle_type = duel_style_label(duel_style_from_rules(normalized, size))
        return AnilLanRework.ui_format("{1} quer um PvP customizado ({2}). Aceitar?", sender_name, battle_type)
      end
      AnilLanRework.ui_format("{1} quer um Duelo {2}v{2}. Aceitar?", sender_name, size)
    end

    def request_custom_duel(peer)
      setup = prompt_custom_duel_setup(peer)
      return nil unless setup
      rules, local_party = setup
      return nil if local_party.empty?
      battle_style = duel_style_label(duel_style_from_rules(rules))
      team_size = local_party.length
      if pbConfirmMessage(AnilLanRework.ui_format("Enviar convite de PvP customizado ({1}, {2} Pokemon) para {3}?", battle_style, team_size, peer.name.to_s))
        request_duel(peer,
          size: duel_size_for_style(rules["style"]),
          party: local_party,
          full_party: $player.party,
          rules: rules
        )
      end
    end

    def request_duel(peer, size: 1, party: nil, full_party: nil, rules: nil)
      duel_rules = normalize_duel_rules(rules)
      duel_rules["style"] = duel_style_from_rules(duel_rules, size)
      selected_party = Array(party)
      selected_party = $player.party if selected_party.empty?
      preview_party = Array(full_party)
      preview_party = $player.party if preview_party.empty?

      effective_size = selected_party.length
      effective_size = size if effective_size <= 0

      battle_id = build_battle_id("duel")
      seed = rand(0x3FFF_FFFF)
      stored_packet = {
        "to_id"         => peer.internal_id,
        "battle_id"     => battle_id,
        "mode"          => "pvp",
        "size"          => effective_size,
        "seed"          => seed,
        "sent_at"       => Time.now.to_f,
        "rules"         => duel_rules,
        "party"         => AnilLanRework::Serializer.serialize_party(preview_party),
        "selected_party" => AnilLanRework::Serializer.serialize_party(selected_party)
      }
      wire_packet = stored_packet.dup
      wire_packet["rules"] = public_duel_rules(duel_rules)
      @outgoing_invites[battle_id] = stored_packet
      AnilLanRework.log("request_duel battle_id=#{battle_id} size=#{size} rules=#{duel_rules.inspect} local_party=#{party_species_names(selected_party).inspect}")
      AnilLanRework.connection.send_packet("battle_invite", wire_packet)
    end

    def nearby_peer_on_same_map(include_unavailable: false)
      return nil unless $game_map && $game_player
      AnilLanRework.players.values.find do |peer|
        next false if peer.map_id.to_i != $game_map.map_id.to_i
        if !include_unavailable
          next false if peer.battle_busy == true
          next false if peer.menu_open == true
        end
        dx = (peer.x.to_i - $game_player.x.to_i).abs
        dy = (peer.y.to_i - $game_player.y.to_i).abs
        next false if [dx, dy].max > AnilLanRework::REMOTE_SPAWN_AUTHORITY_DISTANCE
        true
      end
    end

    def partner_on_same_map
      nearby_peer_on_same_map(include_unavailable: false)
    end

    def local_player_menu_open?
      ($game_temp && $game_temp.in_menu) ? true : false
    rescue
      false
    end

    def local_player_available_for_coop_invite?
      return false if local_player_busy?
      return false if local_player_menu_open?
      return false unless $scene.is_a?(Scene_Map)
      return false if (pbMapInterpreterRunning? rescue false)
      true
    rescue
      false
    end

    def local_player_busy?
      return true if @active_context
      return true if $game_temp&.in_battle
      return true if $game_temp&.player_transferring
      # return true if $scene && !$scene.is_a?(Scene_Map) # Removido para permitir coop em menus
      false
    end

    def peer_unavailable_reason(peer)
      return nil unless peer
      return :battle if peer.battle_busy == true
      return :menu if peer.menu_open == true
      nil
    end

    def battle_response_unavailable_reason(packet)
      return nil unless packet.is_a?(Hash)
      return :menu if packet["menu_open"] == true
      return :battle if packet["busy"] == true
      nil
    end

    def trigger_peer_busy_balloon(peer)
      return unless peer
      return unless $scene && $scene.respond_to?(:spriteset)
      spriteset = $scene.spriteset
      return unless spriteset && spriteset.respond_to?(:addUserAnimation)
      now = (System.uptime rescue Time.now.to_f).to_f
      @peer_busy_balloon_at ||= {}
      key = peer.internal_id.to_s
      last = @peer_busy_balloon_at[key].to_f
      return if last > 0.0 && (now - last) < AnilLanRework::REMOTE_BUSY_BALLOON_COOLDOWN
      @peer_busy_balloon_at[key] = now
      spriteset.addUserAnimation(Settings::EXCLAMATION_ANIMATION_ID, peer.x, peer.y, true, 2) rescue nil
    end

    def notify_unavailable_peer(peer, reason = nil)
      return unless peer
      trigger_peer_busy_balloon(peer)
      message = case reason
                when :battle then AnilLanRework.ui_format("{1} esta em batalha agora.", peer.name.to_s)
                when :menu   then AnilLanRework.ui_format("{1} esta com um menu aberto agora.", peer.name.to_s)
                else              AnilLanRework.ui_format("{1} nao esta disponivel para cooperar agora.", peer.name.to_s)
                end
      pbMessage(message) rescue nil
    end

    def suppress_local_wild_battle?
      false
    end

    def inject_partner(peer, party_blob = nil, battle_id = nil)
      return unless peer
      peer.party_blob = Array(party_blob) if party_blob
      partner_party = AnilLanRework::Serializer.deserialize_party(peer.party_blob)
      active_battle_id = battle_id.to_s
      active_battle_id = @active_context&.battle_id.to_s if active_battle_id.empty?
      AnilLanRework.log("inject_partner battle_id=#{active_battle_id} peer=#{peer.internal_id} blob_size=#{Array(peer.party_blob).length} party_size=#{partner_party.length}")
      if partner_party.empty?
        AnilLanRework.log("inject_partner skipped peer=#{peer.internal_id} empty_party_blob")
        return
      end
      trainer_type = AnilLanRework.trainer_type_for_character(peer.char_name, GameData::TrainerType.keys.first)
      trainer_name = peer.name.to_s.empty? ? "Parceiro" : peer.name.to_s
      $PokemonGlobal.partner = [trainer_type, trainer_name, rand(65_535), partner_party]
      @partner_injected = true
    rescue => e
      AnilLanRework.log("inject_partner error #{e}")
    end

    def remove_partner
      return unless @partner_injected
      $PokemonGlobal.partner = nil
      @partner_injected = false
    rescue
      @partner_injected = false
    end

    def request_coop_battle(kind:, foe_party: nil, foe_trainers: nil, can_override: false)
      return nil if local_player_busy?
      peer = nearby_peer_on_same_map(include_unavailable: true)
      return nil unless peer
      battle_id = build_battle_id(kind.to_s)
      seed = rand(0x3FFF_FFFF)
      AnilLanRework.log("request_coop_battle start battle_id=#{battle_id} kind=#{kind} peer=#{peer.internal_id} foes=#{Array(foe_party).length}")
      AnilLanRework.connection.send_packet("battle_request",
        "to_id"         => peer.internal_id,
        "battle_id"     => battle_id,
        "kind"          => kind.to_s,
        "seed"          => seed,
        "can_override"  => can_override ? true : false,
        "foes"          => AnilLanRework::Serializer.serialize_party(foe_party),
        "foe_trainers"  => AnilLanRework::Serializer.serialize_trainers(foe_trainers),
        "party"         => AnilLanRework::Serializer.serialize_party($player.party)
      )
      response = wait_for_battle_response(battle_id)
      AnilLanRework.log("request_coop_battle response battle_id=#{battle_id} accepted=#{response.is_a?(Hash) ? response['accepted'].inspect : response.inspect}")
      accepted = response.is_a?(Hash) ? (response["accepted"] == true || response["accepted"] == "true") : (response == true)
      if accepted == true
        peer.party_blob = Array(response["party"]) if response.is_a?(Hash) && response["party"]
        activate_context(
          battle_id: battle_id,
          mode: :coop,
          client_index: 0,
          partner_id: peer.internal_id,
          seed: seed,
          rules: {},
          foe_party: foe_party
        )
        inject_partner(peer, nil, battle_id)
        return { battle_id: battle_id, seed: seed, peer: peer }
      end
      unavailable_reason = battle_response_unavailable_reason(response)
      if unavailable_reason
        notify_unavailable_peer(peer, unavailable_reason)
        return false
      end
      if response.is_a?(Hash) && response.key?("accepted") && accepted == false
        pbMessage(_INTL("Convite recusado.")) rescue nil
        return :declined
      end
      nil
    end

    def store_battle_response(packet)
      return unless packet.is_a?(Hash)
      @battle_responses[packet["battle_id"].to_s] = packet
    end

    def wait_for_battle_response(battle_id)
      started = Time.now.to_f
      viewport = Viewport.new(0, 0, Graphics.width, Graphics.height)
      viewport.z = 99_999
      window = Window_UnformattedTextPokemon.newWithSize("Aguardando parceiro...", 0, 0, 360, 64, viewport)
      window.x = (Graphics.width - window.width) / 2
      window.y = (Graphics.height - window.height) / 2
      begin
        loop do
          return @battle_responses.delete(battle_id.to_s) if @battle_responses.key?(battle_id.to_s)
          return nil unless AnilLanRework.connected?
          return nil if Time.now.to_f - started >= 60.0
          AnilLanRework.connection.tick
          AnilLanRework.connection.drain { |packet| AnilLanRework::Router.route_packet(packet) }
          Graphics.update
          Input.update
          window.update rescue nil
        end
      ensure
        window.dispose rescue nil
        viewport.dispose rescue nil
      end
    end

    def store_coop_request(packet)
      return unless packet.is_a?(Hash)
      sender_id = packet["sender_id"].to_s
      return if sender_id.empty? || sender_id == AnilLanRework.self_internal_id
      peer = (AnilLanRework.players[sender_id] ||= AnilLanRework::RemotePeer.new)
      peer.internal_id = sender_id
      peer.party_blob = Array(packet["party"]) if packet["party"]
      unless local_player_available_for_coop_invite?
        AnilLanRework.connection.send_packet("battle_response",
          "to_id"      => sender_id,
          "battle_id"  => packet["battle_id"].to_s,
          "accepted"   => false,
          "busy"       => true,
          "menu_open"  => local_player_menu_open? ? true : false
        )
        return
      end
      @pending_coop_invite = packet
    end

    def update_pending_coop_invite
      return unless @pending_coop_invite
      return unless $scene.is_a?(Scene_Map)
      return if local_player_menu_open?
      return if (pbMapInterpreterRunning? rescue false)

      packet = @pending_coop_invite
      @pending_coop_invite = nil
      sender_id = packet["sender_id"].to_s
      peer = AnilLanRework.players[sender_id]
      sender_name = peer && !peer.name.to_s.empty? ? peer.name.to_s : sender_id
      battle_kind = packet["kind"].to_s == "trainer" ? "batalha contra treinador" : "batalha selvagem"
      accepted = pbConfirmMessage(AnilLanRework.ui_format("{1} quer iniciar uma {2} em coop. Participar?", sender_name, battle_kind))
      AnilLanRework.connection.send_packet("battle_response",
        "to_id"      => sender_id,
        "battle_id"  => packet["battle_id"].to_s,
        "accepted"   => accepted ? true : false,
        "party"      => accepted ? AnilLanRework::Serializer.serialize_party($player.party) : nil
      )
      @pending_coop_start = packet if accepted
    end

    def update_pending_coop_start
      return unless @pending_coop_start
      return unless $scene.is_a?(Scene_Map)
      return if $game_temp&.message_window_showing
      return if $game_temp&.player_transferring
      packet = @pending_coop_start
      @pending_coop_start = nil
      start_coop_battle(packet)
    end

    def start_coop_battle(packet)
      sender_id = packet["sender_id"].to_s
      peer = AnilLanRework.players[sender_id]
      return unless peer
      AnilLanRework.log("start_coop_battle battle_id=#{packet['battle_id']} kind=#{packet['kind']} peer=#{sender_id} foes=#{Array(packet['foes']).length}")
      activate_context(
        battle_id: packet["battle_id"].to_s,
        mode: :coop,
        client_index: 1,
        partner_id: sender_id,
        seed: packet["seed"].to_i,
        rules: {},
        foe_party: nil
      )
      inject_partner(peer, packet["party"], packet["battle_id"])
      if packet["kind"].to_s == "trainer"
        trainers = AnilLanRework::Serializer.deserialize_trainers(packet["foe_trainers"])
        ensure_trainer_rule
        if TrainerBattle.respond_to?(:anil_rework_original_start_core)
          TrainerBattle.anil_rework_original_start_core(*trainers)
        elsif TrainerBattle.respond_to?(:start_core)
          TrainerBattle.start_core(*trainers)
        end
      else
        foes = AnilLanRework::Serializer.deserialize_party(packet["foes"])
        ensure_wild_rule(foes)
        if WildBattle.respond_to?(:anil_rework_original_start)
          foes.empty? ? WildBattle.anil_rework_original_start(can_override: packet["can_override"] == true) :
                        WildBattle.anil_rework_original_start(*foes, can_override: packet["can_override"] == true)
        else
          foes.empty? ? WildBattle.start(can_override: packet["can_override"] == true) :
                        WildBattle.start(*foes, can_override: packet["can_override"] == true)
        end
      end
    rescue => e
      AnilLanRework.log("start_coop_battle error #{e}")
      $game_temp.clear_battle_rules rescue nil
      remove_partner
      clear_context
      AnilLanRework.request_map_graphics_refresh!("coop_start_error", 3)
    end

    def ensure_wild_rule(foe_party)
      rules = ($game_temp.battle_rules rescue {})
      return if rules && rules["size"]
      setBattleRule("2v#{[Array(foe_party).length, 1].max}") rescue nil
    end

    def ensure_trainer_rule
      rules = ($game_temp.battle_rules rescue {})
      return if rules && rules["size"]
      setBattleRule("double") rescue nil
    end

    def send_battle_action(actions)
      return unless @active_context && AnilLanRework.connected?
      payload = {
        "to_id"     => @active_context.partner_id,
        "battle_id" => @active_context.battle_id,
        "actions"   => actions,
        "rng"       => @active_context.rng.snapshot
      }
      party_sync = battle_party_sync_payload
      payload["party_sync"] = party_sync if party_sync
      AnilLanRework.connection.send_packet("battle_action", payload)
    end

    def send_coop_foe_action(idx_battler, action)
      return unless @active_context && @active_context.mode == :coop && AnilLanRework.connected?
      payload = {
        "to_id"     => @active_context.partner_id,
        "battle_id" => @active_context.battle_id,
        "battler"   => idx_battler.to_i,
        "action"    => action,
        "rng"       => @active_context.rng.snapshot
      }
      AnilLanRework.connection.send_packet("battle_foe_action", payload)
    end

    def send_coop_hp_event(packet)
      return unless @active_context && @active_context.mode == :coop && AnilLanRework.connected?
      payload = packet.merge(
        "to_id"               => @active_context.partner_id,
        "battle_id"           => @active_context.battle_id,
        "sender_client_index" => @active_context.client_index.to_i
      )
      AnilLanRework.connection.send_packet("battle_hp_event", payload)
    end

    def send_coop_capture_result(packet)
      return unless @active_context && @active_context.mode == :coop && AnilLanRework.connected?
      payload = packet.merge(
        "to_id"               => @active_context.partner_id,
        "battle_id"           => @active_context.battle_id,
        "sender_client_index" => @active_context.client_index.to_i
      )
      AnilLanRework.connection.send_packet("battle_capture_result", payload)
    end

    BATTLER_EFFECT_IDS = PBEffects.constants.map { |name| PBEffects.const_get(name) rescue nil }.compact.select do |id|
      (0..116).include?(id) || (400..416).include?(id)
    end.sort.freeze
    POSITION_EFFECT_IDS = PBEffects.constants.map { |name| PBEffects.const_get(name) rescue nil }.compact.select { |id| (700..708).include?(id) }.sort.freeze
    SIDE_EFFECT_IDS     = PBEffects.constants.map { |name| PBEffects.const_get(name) rescue nil }.compact.select { |id| (800..821).include?(id) }.sort.freeze
    FIELD_EFFECT_IDS    = PBEffects.constants.map { |name| PBEffects.const_get(name) rescue nil }.compact.select { |id| (900..912).include?(id) }.sort.freeze

    EFFECT_BATTLER_INDEX_IDS = [
      PBEffects::Attract,
      PBEffects::BideTarget,
      PBEffects::CounterTarget,
      PBEffects::DestinyBondTarget,
      PBEffects::JawLock,
      PBEffects::LeechSeed,
      PBEffects::LockOnPos,
      PBEffects::MeanLook,
      PBEffects::MirrorCoatTarget,
      PBEffects::Octolock,
      PBEffects::PerishSongUser,
      PBEffects::SkyDrop,
      PBEffects::TrappingUser,
      PBEffects::FutureSightUserIndex,
      PBEffects::SyrupyUser
    ].freeze

    def effect_ids_for_scope(scope)
      case scope
      when :battler  then BATTLER_EFFECT_IDS
      when :position then POSITION_EFFECT_IDS
      when :side     then SIDE_EFFECT_IDS
      when :field    then FIELD_EFFECT_IDS
      else []
      end
    end

    def serialize_packet_value(value)
      case value
      when NilClass
        { "__anil_kind" => "nil" }
      when TrueClass, FalseClass, Integer, Float, String
        value
      when Symbol
        { "__anil_kind" => "symbol", "value" => value.to_s }
      when Array
        { "__anil_kind" => "array", "values" => value.map { |entry| serialize_packet_value(entry) } }
      when Hash
        {
          "__anil_kind" => "hash",
          "entries"     => value.map { |key, entry| [serialize_packet_value(key), serialize_packet_value(entry)] }
        }
      else
        if value.respond_to?(:id)
          serialize_packet_value(value.id)
        else
          { "__anil_kind" => "unsupported", "class" => value.class.name.to_s }
        end
      end
    end

    def deserialize_packet_value(payload)
      return payload unless payload.is_a?(Hash) && payload["__anil_kind"]
      case payload["__anil_kind"]
      when "nil"
        nil
      when "symbol"
        payload["value"].to_s.empty? ? nil : (payload["value"].to_sym rescue payload["value"])
      when "array"
        Array(payload["values"]).map { |entry| deserialize_packet_value(entry) }
      when "hash"
        Array(payload["entries"]).each_with_object({}) do |entry, hash|
          next unless entry.is_a?(Array) && entry.length == 2
          hash[deserialize_packet_value(entry[0])] = deserialize_packet_value(entry[1])
        end
      else
        nil
      end
    end

    def translate_snapshot_battler_index(index, sender_client_index, battle)
      idx = index.to_i
      return idx if idx < 0
      translate_remote_battler_index(idx, sender_client_index, battle)
    rescue
      idx
    end

    def serialize_effect_value(scope, effect_id, value, owner = nil)
      return { "__anil_kind" => "battler_index", "value" => value.to_i } if EFFECT_BATTLER_INDEX_IDS.include?(effect_id.to_i)
      if scope == :battler && effect_id.to_i == PBEffects::Illusion
        party = owner ? (owner.battle.pbParty(owner.index) rescue nil) : nil
        party_index = Array(party).index(value)
        return { "__anil_kind" => "illusion", "party_index" => party_index } if !party_index.nil?
      end
      if scope == :battler && effect_id.to_i == PBEffects::Commander
        return {
          "__anil_kind" => "commander",
          "values"      => Array(value).each_with_index.map { |entry, idx| idx == 0 ? { "__anil_kind" => "battler_index", "value" => entry.to_i } : serialize_packet_value(entry) }
        }
      end
      serialize_packet_value(value)
    rescue => e
      AnilLanRework.log("serialize_effect_value error scope=#{scope} effect=#{effect_id} #{e.class}: #{e.message}")
      { "__anil_kind" => "unsupported", "class" => value.class.name.to_s }
    end

    def deserialize_effect_value(scope, effect_id, payload, sender_client_index, battle, owner = nil)
      if payload.is_a?(Hash) && payload["__anil_kind"] == "battler_index"
        return translate_snapshot_battler_index(payload["value"], sender_client_index, battle)
      end
      if scope == :battler && effect_id.to_i == PBEffects::Illusion &&
         payload.is_a?(Hash) && payload["__anil_kind"] == "illusion"
        party = owner ? (owner.battle.pbParty(owner.index) rescue nil) : nil
        return Array(party)[payload["party_index"].to_i]
      end
      if scope == :battler && effect_id.to_i == PBEffects::Commander &&
         payload.is_a?(Hash) && payload["__anil_kind"] == "commander"
        return Array(payload["values"]).each_with_index.map do |entry, idx|
          idx == 0 ? deserialize_effect_value(scope, effect_id, entry, sender_client_index, battle, owner) : deserialize_packet_value(entry)
        end
      end
      deserialize_packet_value(payload)
    end

    def serialize_effect_entries(scope, effects, owner = nil)
      effect_ids_for_scope(scope).map do |effect_id|
        {
          "id"    => effect_id.to_i,
          "value" => serialize_effect_value(scope, effect_id, effects[effect_id], owner)
        }
      end
    end

    def apply_effect_entries_to_collection(collection, scope, entries, sender_client_index, battle, owner = nil)
      Array(entries).each do |entry|
        next unless entry.is_a?(Hash)
        effect_id = entry["id"].to_i
        collection[effect_id] = deserialize_effect_value(scope, effect_id, entry["value"], sender_client_index, battle, owner)
      end
    rescue => e
      AnilLanRework.log("apply_effect_entries_to_collection error scope=#{scope} #{e.class}: #{e.message}")
    end

    def serialize_battler_snapshot(battler)
      status_id = battler.status rescue nil
      status_id = nil if status_id.to_s.empty? || status_id.to_sym == :NONE rescue false
      {
        "battler"      => battler.index.to_i,
        "status"       => status_id ? status_id.to_s : nil,
        "status_count" => (battler.statusCount.to_i rescue 0),
        "effects"      => serialize_effect_entries(:battler, battler.effects, battler)
      }
    end

    def serialize_coop_status_snapshot(battle)
      {
        "battlers"  => battle.battlers.compact.map { |battler| serialize_battler_snapshot(battler) },
        "positions" => Array(battle.positions).each_with_index.map { |position, index| { "position" => index, "effects" => serialize_effect_entries(:position, position.effects) } },
        "sides"     => Array(battle.sides).each_with_index.map { |side, index| { "side" => index, "effects" => serialize_effect_entries(:side, side.effects) } },
        "field"     => { "effects" => serialize_effect_entries(:field, battle.field.effects) }
      }
    rescue
      {
        "battlers"  => [],
        "positions" => [],
        "sides"     => [],
        "field"     => { "effects" => [] }
      }
    end

    def send_battle_status_snapshot(battle)
      return unless @active_context && AnilLanRework.connected? && battle
      snapshot = serialize_coop_status_snapshot(battle)
      payload = {
        "to_id"               => @active_context.partner_id,
        "battle_id"           => @active_context.battle_id,
        "sender_client_index" => @active_context.client_index.to_i
      }.merge(snapshot)
      AnilLanRework.log("SEND battle_status_event battle_id=#{@active_context.battle_id} battlers=#{Array(snapshot['battlers']).length} positions=#{Array(snapshot['positions']).length} sides=#{Array(snapshot['sides']).length} field_effects=#{Array(snapshot.dig('field', 'effects')).length}")
      AnilLanRework.connection.send_packet("battle_status_event", payload)
    end

    def canonical_hash_value(value)
      case value
      when Hash
        "{" + value.keys.sort_by { |key| key.to_s }.map { |key| "#{key}=#{canonical_hash_value(value[key])}" }.join("|") + "}"
      when Array
        "[" + value.map { |entry| canonical_hash_value(entry) }.join(",") + "]"
      when NilClass
        "nil"
      when TrueClass
        "true"
      when FalseClass
        "false"
      else
        value.to_s
      end
    end

    def fnv1a32(str)
      hash = 0x811C9DC5
      str.to_s.each_byte do |byte|
        hash ^= byte
        hash = (hash * 0x01000193) & 0xFFFFFFFF
      end
      hash
    end

    def serialize_pvp_battler_state(battler)
      stages = (battler.stages rescue {})
      {
        "battler"      => battler.index.to_i,
        "pokemon_idx"  => (battler.pokemonIndex.to_i rescue -1),
        "species"      => (battler.species.to_s rescue ""),
        "form"         => (battler.form.to_i rescue 0),
        "level"        => (battler.level.to_i rescue 0),
        "hp"           => (battler.hp.to_i rescue 0),
        "totalhp"      => (battler.totalhp.to_i rescue 0),
        "status"       => ((battler.status || :NONE).to_s rescue "NONE"),
        "status_count" => (battler.statusCount.to_i rescue 0),
        "ability"      => (battler.ability_id.to_s rescue battler.ability.to_s rescue ""),
        "item"         => (battler.item_id.to_s rescue battler.item.to_s rescue ""),
        "stages"       => stages.keys.map(&:to_s).sort.map { |key| [key, stages[key.to_sym] || stages[key]] },
        "effects"      => serialize_effect_entries(:battler, battler.effects, battler),
        "moves"        => Array(battler.moves).map do |move|
          {
            "id"   => (move&.id.to_s rescue ""),
            "pp"   => (move&.pp.to_i rescue 0),
            "ppup" => (move&.ppup.to_i rescue 0)
          }
        end
      }
    rescue => e
      AnilLanRework.log("serialize_pvp_battler_state error #{e.class}: #{e.message}")
      { "battler" => (battler&.index.to_i rescue -1), "error" => e.class.name.to_s }
    end

    def serialize_pvp_turn_state(battle)
      {
        "turn"      => (battle.turnCount.to_i rescue 0),
        "decision"  => (battle.decision.to_i rescue 0),
        "battlers"  => battle.battlers.compact.map { |battler| serialize_pvp_battler_state(battler) },
        "positions" => Array(battle.positions).each_with_index.map { |position, index| { "position" => index, "effects" => serialize_effect_entries(:position, position.effects) } },
        "sides"     => Array(battle.sides).each_with_index.map { |side, index| { "side" => index, "effects" => serialize_effect_entries(:side, side.effects) } },
        "field"     => { "effects" => serialize_effect_entries(:field, battle.field.effects) }
      }
    rescue => e
      AnilLanRework.log("serialize_pvp_turn_state error #{e.class}: #{e.message}")
      { "turn" => (battle.turnCount.to_i rescue 0), "error" => e.class.name.to_s }
    end

    def pvp_turn_state_hash(battle)
      fnv1a32(canonical_hash_value(serialize_pvp_turn_state(battle)))
    end

    def send_pvp_turn_hash(battle)
      return nil unless battle && @active_context && @active_context.mode == :pvp && AnilLanRework.connected?
      turn = battle.turnCount.to_i
      state_hash = pvp_turn_state_hash(battle)
      AnilLanRework.connection.send_packet("battle_turn_hash",
        "to_id"      => @active_context.partner_id,
        "battle_id"  => @active_context.battle_id,
        "turn"       => turn,
        "state_hash" => state_hash
      )
      state_hash
    end

    def queue_remote_turn_hash(packet)
      return unless packet.is_a?(Hash)
      battle_id = packet["battle_id"].to_s
      if @active_context && battle_id == @active_context.battle_id
        @active_context.pending_turn_hashes << packet
      else
        (@buffered_turn_hashes[battle_id] ||= []) << packet
      end
    end

    def next_remote_turn_hash(expected_turn = nil)
      return nil unless @active_context
      return @active_context.pending_turn_hashes.shift if expected_turn.nil?
      index = @active_context.pending_turn_hashes.index { |packet| packet["turn"].to_i == expected_turn.to_i }
      index ? @active_context.pending_turn_hashes.delete_at(index) : nil
    end

    def wait_for_remote_turn_hash(expected_turn)
      started = Time.now.to_f
      viewport, window = build_wait_window(wait_text_for_turn_hash)
      loop do
        pump_network
        packet = next_remote_turn_hash(expected_turn)
        return packet if packet
        return nil unless AnilLanRework.connected?
        return nil if Time.now.to_f - started >= AnilLanRework::TURN_TIMEOUT
        Graphics.update
        Input.update
        window.update rescue nil
      end
    ensure
      dispose_wait_window(viewport, window)
    end

    def verify_pvp_turn_hash!(battle)
      return true unless battle && @active_context && @active_context.mode == :pvp && AnilLanRework.connected?
      turn = battle.turnCount.to_i
      local_hash = send_pvp_turn_hash(battle)
      packet = wait_for_remote_turn_hash(turn)
      return false unless packet
      remote_hash = packet["state_hash"].to_i & 0xFFFFFFFF
      return true if remote_hash == local_hash
      AnilLanRework.log("pvp turn hash mismatch battle_id=#{@active_context.battle_id} turn=#{turn} local=#{local_hash} remote=#{remote_hash}")
      recover_pvp_state_after_hash_mismatch(battle, turn)
      battle.pbDisplayBrief(_INTL("Dessincronizacao detectada no turno {1}.", turn)) rescue nil
      false
    end

    def recover_pvp_state_after_hash_mismatch(battle, turn = nil)
      ctx = @active_context
      return unless battle && ctx && ctx.mode == :pvp && AnilLanRework.connected?
      if ctx.client_index.to_i == 0
        AnilLanRework.log("pvp mismatch recovery send snapshot battle_id=#{ctx.battle_id} turn=#{turn}")
        send_battle_status_snapshot(battle)
        return
      end
      started = Time.now.to_f
      loop do
        pump_network
        break if ctx.pending_status_events && !ctx.pending_status_events.empty?
        break if Time.now.to_f - started >= 1.0
        Graphics.update rescue nil
        Input.update rescue nil
      end
      if ctx.pending_status_events && !ctx.pending_status_events.empty?
        AnilLanRework.log("pvp mismatch recovery apply snapshot battle_id=#{ctx.battle_id} turn=#{turn}")
        flush_remote_status_events
      else
        AnilLanRework.log("pvp mismatch recovery snapshot timeout battle_id=#{ctx.battle_id} turn=#{turn}")
      end
    rescue => e
      AnilLanRework.log("recover_pvp_state_after_hash_mismatch error #{e.class}: #{e.message}")
    end

    def send_called_move_resolution(battle, idx_battler, move_id, resolved_target = nil)
      return unless battle && move_id
      ctx = @active_context
      return unless ctx && [:pvp, :coop].include?(ctx.mode) && AnilLanRework.connected?
      payload = {
        "to_id"         => ctx.partner_id,
        "battle_id"     => ctx.battle_id,
        "battler"       => idx_battler.to_i,
        "source_move"   => "METRONOME",
        "resolved_move" => move_id.to_s,
        "sender_client_index" => ctx.client_index.to_i
      }
      payload["rng"] = ctx.rng.snapshot if ctx.rng
      payload["resolved_target"] = resolved_target if !resolved_target.nil?
      AnilLanRework.log("SEND battle_called_move battle_id=#{ctx.battle_id} battler=#{idx_battler} move=#{move_id} target=#{resolved_target.inspect} rng=#{payload['rng'].inspect}")
      AnilLanRework.connection.send_packet("battle_called_move", payload)
    end

    def serialize_called_move_target(battle, idx_battler, move_id)
      return nil unless battle && move_id
      battler = battle.battlers[idx_battler.to_i] rescue nil
      return nil unless battler
      move = Battle::Move.from_pokemon_move(battle, Pokemon::Move.new(move_id))
      return nil unless move
      choice = [:UseMove, -1, move, -1]
      rng_snapshot = @active_context&.rng&.snapshot
      begin
        targets = battler.pbFindTargets(choice, move, battler)
      ensure
        @active_context&.rng&.restore(rng_snapshot) if rng_snapshot
      end
      target_index = targets&.first&.index
      serialize_remote_target(battle, idx_battler, target_index)
    rescue => e
      AnilLanRework.log("serialize_called_move_target error #{e}")
      nil
    end

    def send_coop_foe_turn(actions, rng_snapshot = nil)
      return unless @active_context && @active_context.mode == :coop && AnilLanRework.connected?
      payload = {
        "to_id"     => @active_context.partner_id,
        "battle_id" => @active_context.battle_id,
        "actions"   => actions
      }
      payload["rng"] = rng_snapshot if rng_snapshot
      AnilLanRework.connection.send_packet("battle_foe_turn", payload)
    end

    def queue_remote_action(packet)
      return unless packet.is_a?(Hash)
      battle_id = packet["battle_id"].to_s
      AnilLanRework.log("coop queue action battle_id=#{battle_id} actions=#{Array(packet['actions']).inspect}")
      apply_embedded_party_sync(packet)
      packet_rng = packet["rng"]
      actions = Array(packet["actions"]).map do |action|
        if packet_rng.is_a?(Hash) && action.is_a?(Hash)
          action.merge("__anil_rng" => packet_rng)
        else
          action
        end
      end
      return if actions.empty?
      if @active_context && @active_context.battle_id == battle_id
        @active_context.pending_actions << actions
      else
        (@buffered_actions[battle_id] ||= []) << actions
      end
    end

    def queue_remote_foe_action(packet)
      return unless packet.is_a?(Hash)
      battle_id = packet["battle_id"].to_s
      battler = packet["battler"].to_i
      action = packet["action"]
      AnilLanRework.log("coop queue foe action battle_id=#{battle_id} battler=#{battler} kind=#{action.is_a?(Hash) ? action['kind'] : action.inspect}")
      if @active_context && @active_context.battle_id == battle_id
        @active_context.pending_foe_actions << packet
      else
        (@buffered_foe_actions[battle_id] ||= []) << packet
      end
    end

    def queue_remote_hp_event(packet)
      return unless packet.is_a?(Hash)
      battle_id = packet["battle_id"].to_s
      battler = packet["battler"].to_i
      kind = packet["hp_kind"].to_s
      translated_battler = battler
      if @active_context && @active_context.mode == :coop
        sender_client_index = if packet.key?("sender_client_index")
          packet["sender_client_index"].to_i
        else
          @active_context.client_index.to_i == 0 ? 1 : 0
        end
        translated_battler = if packet["battler_ref"].is_a?(Hash)
          resolve_coop_battler_reference(@active_context.battle, packet["battler_ref"], battler)
        else
          translate_coop_battler_index(
            battler,
            sender_client_index,
            @active_context.client_index.to_i,
            @active_context.battle
          )
        end
      end
      packet = packet.merge(
        "remote_battler" => battler,
        "battler"        => translated_battler
      )
      AnilLanRework.log("coop queue hp event battle_id=#{battle_id} battler=#{translated_battler} remote_battler=#{battler} kind=#{kind} old=#{packet['old_hp'].inspect} new=#{packet['new_hp'].inspect} delta=#{packet['delta'].inspect}")
      if @active_context && @active_context.battle_id == battle_id
        @active_context.pending_hp_events << packet
      else
        (@buffered_hp_events[battle_id] ||= []) << packet
      end
    end

    def queue_remote_status_event(packet)
      return unless packet.is_a?(Hash)
      battle_id = packet["battle_id"].to_s
      sender_client_index = if packet.key?("sender_client_index")
        packet["sender_client_index"].to_i
      elsif @active_context
        @active_context.client_index.to_i == 0 ? 1 : 0
      else
        0
      end
      packet = packet.merge("sender_client_index" => sender_client_index)
      AnilLanRework.log("coop queue status event battle_id=#{battle_id} battlers=#{Array(packet['battlers'] || packet['statuses']).length} positions=#{Array(packet['positions']).length} sides=#{Array(packet['sides']).length} field_effects=#{Array(packet.dig('field', 'effects')).length}")
      if @active_context && @active_context.battle_id == battle_id
        @active_context.pending_status_events << packet
      else
        (@buffered_status_events[battle_id] ||= []) << packet
      end
    end

    def queue_remote_text_step(packet)
      return unless packet.is_a?(Hash)
      battle_id = packet["battle_id"].to_s
      step = packet["step"].to_i
      packet = packet.merge("step" => step)
      if @active_context && @active_context.battle_id == battle_id
        @active_context.pending_text_steps << packet
      else
        (@buffered_text_steps[battle_id] ||= []) << packet
      end
    end

    def queue_remote_text_state(packet)
      return unless packet.is_a?(Hash)
      battle_id = packet["battle_id"].to_s
      step = packet["step"].to_i
      state = packet["state"].to_s
      return if step <= 0 || state.empty?
      packet = packet.merge("step" => step, "state" => state)
      if @active_context && @active_context.battle_id == battle_id
        @active_context.pending_text_states << packet
      else
        (@buffered_text_states[battle_id] ||= []) << packet
      end
    end

    def queue_remote_manual_lock(packet)
      return unless packet.is_a?(Hash)
      battle_id = packet["battle_id"].to_s
      if @active_context && @active_context.battle_id == battle_id
        apply_remote_manual_lock_packet(packet, @active_context)
      else
        @buffered_manual_locks[battle_id] = packet
      end
    rescue => e
      AnilLanRework.log("battle manual lock queue error #{e.class}: #{e.message}")
    end

    def consume_remote_text_steps(ctx = nil)
      ctx ||= @active_context
      return unless ctx
      ctx.pending_text_steps ||= []
      ctx.remote_text_packets ||= {}
      while !ctx.pending_text_steps.empty?
        packet = ctx.pending_text_steps.shift
        step = packet["step"].to_i
        next if step <= 0
        ctx.remote_text_packets[step] = packet
        if step > ctx.remote_text_step.to_i
          ctx.remote_text_step = step
          AnilLanRework.log("battle text step recv battle_id=#{ctx.battle_id} step=#{step}")
        end
      end
      min_step = ctx.remote_text_step.to_i - 6
      ctx.remote_text_packets.delete_if { |step, _packet| step.to_i < min_step } if min_step > 0
    end

    def consume_remote_text_states(ctx = nil)
      ctx ||= @active_context
      return unless ctx
      ctx.pending_text_states ||= []
      ctx.remote_text_states ||= {}
      while !ctx.pending_text_states.empty?
        packet = ctx.pending_text_states.shift
        step = packet["step"].to_i
        state = packet["state"].to_s
        next if step <= 0 || state.empty?
        ctx.remote_text_states[step] ||= {}
        ctx.remote_text_states[step][state] = packet
        AnilLanRework.log("battle text state recv battle_id=#{ctx.battle_id} step=#{step} state=#{state}")
      end
      min_step = [ctx.local_text_step.to_i, ctx.remote_text_step.to_i].max - 6
      ctx.remote_text_states.delete_if { |step, _states| step.to_i < min_step } if min_step > 0
    end

    def normalize_text_step_message(message)
      text = message.to_s.dup
      text.gsub!(/\\wt\[\d+\]/i, "")
      text.gsub!(/\s+/, " ")
      text.strip!
      text
    rescue
      message.to_s
    end

    def authoritative_text_sender?(ctx = nil)
      ctx ||= @active_context
      return false unless ctx
      ctx.client_index.to_i == 0
    end

    def anil_is_manual_message?(msg)
      m = normalize_text_step_message(msg).downcase
      return true if m.include?("subiu para o n")   # nível / nivel
      return true if m.include?("subiu ao nivel")
      return true if m.include?("subio al nivel")
      return true if m.include?("subió al nivel")
      return true if m.include?("aprendeu")
      return true if m.include?("aprendio")
      return true if m.include?("aprendió")
      return true if m.include?("tentando aprender")
      return true if m.include?("quiere aprender")
      return true if m.include?("deseja esquecer")
      return true if m.include?("quer esquecer")
      return true if m.include?("olvide un movimiento")
      return true if m.include?("esqueceu")
      return true if m.include?("olvido")
      return true if m.include?("olvidó")
      return true if m.include?("deixou de aprender")
      return true if m.include?("no aprendio")
      return true if m.include?("no aprendió")
      false
    end

    def anil_is_fugitive_message?(msg)
      normalized = normalize_text_step_message(msg).downcase
      return false if normalized.empty?
      LAN_FUGITIVE_TEXT_FRAGMENTS.any? { |fragment| normalized.include?(fragment) }
    rescue
      false
    end

    def anil_should_skip_local_battle_message?(msg, ctx = nil)
      ctx ||= @active_context
      return false unless ctx && ctx.mode == :coop
      anil_is_fugitive_message?(msg)
    rescue
      false
    end

    def sync_message_step(message = nil)
      ctx = @active_context
      return message unless ctx && [:pvp, :coop].include?(ctx.mode) && AnilLanRework.connected?
      if anil_should_skip_local_battle_message?(message, ctx)
        preview = normalize_text_step_message(message)[0, 80]
        AnilLanRework.log("battle fugitive text suppressed battle_id=#{ctx.battle_id} msg=#{preview.inspect}")
        return :__anil_skip_local_message__
      end
      consume_remote_text_steps(ctx)
      ctx.local_text_step = ctx.local_text_step.to_i + 1
      local_step = ctx.local_text_step.to_i
      resolved_message = message
      normalized_message = normalize_text_step_message(message)
      preview = normalized_message[0, 60]
      AnilLanRework.connection.send_packet("battle_text_step",
        "to_id"     => ctx.partner_id,
        "battle_id" => ctx.battle_id,
        "step"      => local_step,
        "message"   => message.to_s,
        "msg_key"   => normalized_message
      )
      AnilLanRework.log("battle text step send battle_id=#{ctx.battle_id} step=#{local_step} msg=#{preview}")
      minimum_remote_step = local_step - text_lead_limit(ctx)
      return resolved_message if minimum_remote_step <= 0
      started = Time.now.to_f
      while ctx.remote_text_step.to_i < minimum_remote_step
        break unless AnilLanRework.connected?
        break if Time.now.to_f - started >= AnilLanRework::LAN_BATTLE_TEXT_SYNC_TIMEOUT
        pump_network
        flush_remote_party_refresh
        flush_remote_status_events
        consume_remote_text_steps(ctx)
        Graphics.update
        Input.update
      end
      remote_packet = ctx.remote_text_packets[local_step] rescue nil
      if remote_packet
        remote_key = remote_packet["msg_key"].to_s
        remote_message = remote_packet["message"].to_s
        if !normalized_message.empty? && !remote_key.empty? && remote_key != normalized_message
          AnilLanRework.log(
            "battle text step mismatch battle_id=#{ctx.battle_id} step=#{local_step} " \
            "local=#{normalized_message.inspect} remote=#{remote_key.inspect}"
          )
          if ctx.mode == :coop
            side = authoritative_text_sender?(ctx) ? "remote_fugitive_or_divergent" : "local_fugitive_or_divergent"
            AnilLanRework.log("battle text mismatch classified battle_id=#{ctx.battle_id} step=#{local_step} side=#{side}")
          end
          if ctx.mode == :coop && !authoritative_text_sender?(ctx) && !remote_message.empty?
            resolved_message = remote_message
          end
        end
      elsif ctx.mode == :coop
        AnilLanRework.log(
          "battle text missing remote step battle_id=#{ctx.battle_id} step=#{local_step} " \
          "authoritative=#{authoritative_text_sender?(ctx)} local=#{normalized_message.inspect}"
        )
      end
      resolved_message
    rescue => e
      AnilLanRework.log("battle text sync error #{e.class}: #{e.message}")
      message
    end

    def sync_text_display_state(step, state, kind = nil, wait_for_remote = true)
      ctx = @active_context
      return true unless ctx && [:pvp, :coop].include?(ctx.mode) && AnilLanRework.connected?
      step = step.to_i
      state = state.to_s
      kind = kind.to_s
      return true if step <= 0 || state.empty?
      consume_remote_text_states(ctx)
      AnilLanRework.connection.send_packet("battle_text_state",
        "to_id"     => ctx.partner_id,
        "battle_id" => ctx.battle_id,
        "step"      => step,
        "state"     => state,
        "kind"      => kind
      )
      AnilLanRework.log("battle text state send battle_id=#{ctx.battle_id} step=#{step} state=#{state} kind=#{kind}")
      return true unless wait_for_remote
      started = Time.now.to_f
      while !(ctx.remote_text_states[step] && ctx.remote_text_states[step][state])
        break unless AnilLanRework.connected?
        break if Time.now.to_f - started >= AnilLanRework::LAN_BATTLE_TEXT_SYNC_TIMEOUT
        pump_network
        flush_remote_party_refresh
        flush_remote_status_events
        consume_remote_text_steps(ctx)
        consume_remote_text_states(ctx)
        Graphics.update
        Input.update
      end
      synced = !!(ctx.remote_text_states[step] && ctx.remote_text_states[step][state])
      if !synced
        AnilLanRework.log("battle text state timeout battle_id=#{ctx.battle_id} step=#{step} state=#{state} kind=#{kind}")
      end
      synced
    rescue => e
      AnilLanRework.log("battle text state sync error #{e.class}: #{e.message}")
      true
    end

    def remote_text_state_synced?(step, state, ctx = nil)
      ctx ||= @active_context
      return false unless ctx
      step = step.to_i
      state = state.to_s
      return false if step <= 0 || state.empty?
      consume_remote_text_states(ctx)
      !!(ctx.remote_text_states[step] && ctx.remote_text_states[step][state])
    rescue
      false
    end

    def queue_remote_capture_result(packet)
      return unless packet.is_a?(Hash)
      battle_id = packet["battle_id"].to_s
      battler = packet["battler"].to_i
      AnilLanRework.log("coop queue capture result battle_id=#{battle_id} battler=#{battler} shakes=#{packet['num_shakes'].inspect} critical=#{packet['critical'].inspect}")
      if @active_context && @active_context.battle_id == battle_id
        @active_context.pending_capture_results << packet
      else
        (@buffered_capture_results[battle_id] ||= []) << packet
      end
    end

    def queue_remote_called_move(packet)
      return unless packet.is_a?(Hash)
      battle_id = packet["battle_id"].to_s
      battler = packet["battler"].to_i
      translated_battler = battler
      if @active_context && [:pvp, :coop].include?(@active_context.mode)
        sender_client_index = if packet.key?("sender_client_index")
          packet["sender_client_index"].to_i
        else
          @active_context.client_index.to_i == 0 ? 1 : 0
        end
        translated_battler = translate_remote_battler_index(
          battler,
          sender_client_index,
          @active_context.battle
        )
      end
      packet = packet.merge(
        "remote_battler" => battler,
        "battler"        => translated_battler
      )
      local_rng = @active_context&.rng&.snapshot rescue nil
      AnilLanRework.log("coop queue called move battle_id=#{battle_id} battler=#{translated_battler} remote_battler=#{battler} move=#{packet['resolved_move']} target=#{packet['resolved_target'].inspect} packet_rng=#{packet['rng'].inspect} local_rng=#{local_rng.inspect}")
      if @active_context && @active_context.battle_id == battle_id
        @active_context.pending_called_moves << packet
      else
        (@buffered_called_moves[battle_id] ||= []) << packet
      end
    end

    def queue_remote_foe_turn(packet)
      return unless packet.is_a?(Hash)
      battle_id = packet["battle_id"].to_s
      action_count = Array(packet["actions"]).length
      AnilLanRework.log("coop queue foe turn battle_id=#{battle_id} count=#{action_count}")
      if @active_context && @active_context.battle_id == battle_id
        @active_context.pending_foe_turns << packet
      else
        (@buffered_foe_turns[battle_id] ||= []) << packet
      end
    end

    def next_remote_action
      return nil unless @active_context
      @active_context.pending_actions.shift
    end

    def next_remote_foe_action(idx_battler = nil)
      return nil unless @active_context
      return @active_context.pending_foe_actions.shift if idx_battler.nil?
      index = @active_context.pending_foe_actions.index { |packet| packet["battler"].to_i == idx_battler.to_i }
      index ? @active_context.pending_foe_actions.delete_at(index) : nil
    end

    def next_remote_hp_event(idx_battler = nil, hp_kind = nil)
      return nil unless @active_context
      return @active_context.pending_hp_events.shift if idx_battler.nil? && hp_kind.nil?
      index = @active_context.pending_hp_events.index do |packet|
        battler_match = idx_battler.nil? || packet["battler"].to_i == idx_battler.to_i
        kind_match = hp_kind.nil? || packet["hp_kind"].to_s == hp_kind.to_s
        battler_match && kind_match
      end
      index ? @active_context.pending_hp_events.delete_at(index) : nil
    end

    def pending_remote_hp_event_for_other_battler?(idx_battler, hp_kind = nil)
      return false unless @active_context
      @active_context.pending_hp_events.any? do |packet|
        next false if hp_kind && packet["hp_kind"].to_s != hp_kind.to_s
        packet["battler"].to_i != idx_battler.to_i
      end
    rescue
      false
    end

    def pending_remote_hp_event_summary
      return "" unless @active_context
      @active_context.pending_hp_events.map do |packet|
        "#{packet['battler']}:#{packet['hp_kind']}:#{packet['old_hp']}->#{packet['new_hp']}"
      end.join(",")
    rescue
      ""
    end

    def pending_remote_hp_event_for_battler?(idx_battler, hp_kind = nil)
      return false unless @active_context
      @active_context.pending_hp_events.any? do |packet|
        battler_match = packet["battler"].to_i == idx_battler.to_i
        kind_match = hp_kind.nil? || packet["hp_kind"].to_s == hp_kind.to_s
        battler_match && kind_match
      end
    rescue
      false
    end

    def extract_valid_remote_hp_event(idx_battler, hp_kind)
      loop do
        packet = next_remote_hp_event(idx_battler, hp_kind)
        return nil unless packet
        battle = @active_context&.battle
        battler = battle&.battlers&.[](idx_battler.to_i) rescue nil
        if battler && packet.key?("old_hp") && battler.hp.to_i != packet["old_hp"].to_i
          AnilLanRework.log("coop stale hp event discard battle_id=#{@active_context&.battle_id} battler=#{idx_battler} kind=#{hp_kind} current=#{battler.hp.to_i} packet_old=#{packet['old_hp'].to_i} packet_new=#{packet['new_hp'].to_i}")
          next
        end
        return packet
      end
    end

    def next_remote_foe_turn
      return nil unless @active_context
      @active_context.pending_foe_turns.shift
    end

    def next_remote_called_move(idx_battler = nil)
      return nil unless @active_context
      return @active_context.pending_called_moves.shift if idx_battler.nil?
      index = @active_context.pending_called_moves.index do |packet|
        packet["battler"].to_i == idx_battler.to_i
      end
      index ? @active_context.pending_called_moves.delete_at(index) : nil
    end

    def next_remote_capture_result(idx_battler = nil)
      return nil unless @active_context
      return @active_context.pending_capture_results.shift if idx_battler.nil?
      index = @active_context.pending_capture_results.index do |packet|
        packet["battler"].to_i == idx_battler.to_i
      end
      index ? @active_context.pending_capture_results.delete_at(index) : nil
    end

    def wait_for_remote_actions(waiting_text = nil)
      started = Time.now.to_f
      viewport = Viewport.new(0, 0, Graphics.width, Graphics.height)
      viewport.z = 99_999
      base_text = waiting_text || "Aguardando parceiro..."
      window = Window_UnformattedTextPokemon.newWithSize(base_text, 0, 0, Graphics.width, 64, viewport)
      window.y = (Graphics.height - window.height) / 2
      begin
        loop do
          actions = next_remote_action
          return actions if actions
          return nil unless AnilLanRework.connected?

          if remote_manual_lock?
            started = Time.now.to_f
            window.text = manual_wait_text if window
          elsif window && window.text != base_text
            window.text = base_text
          end

          return nil if Time.now.to_f - started >= AnilLanRework::TURN_TIMEOUT
          AnilLanRework.connection.tick
          AnilLanRework.connection.drain { |packet| AnilLanRework::Router.route_packet(packet) }
          flush_remote_party_refresh
          flush_remote_status_events
          Graphics.update
          Input.update
          window.update rescue nil
        end
      ensure
        window.dispose rescue nil
        viewport.dispose rescue nil
      end
    end

    def wait_for_remote_foe_action(idx_battler, waiting_text = nil)
      started = Time.now.to_f
      viewport = Viewport.new(0, 0, Graphics.width, Graphics.height)
      viewport.z = 99_999
      base_text = waiting_text || "Sincronizando inimigo..."
      window = Window_UnformattedTextPokemon.newWithSize(base_text, 0, 0, Graphics.width, 64, viewport)
      window.y = (Graphics.height - window.height) / 2
      begin
        loop do
          packet = next_remote_foe_action(idx_battler)
          return packet if packet
          return nil unless AnilLanRework.connected?

          if remote_manual_lock?
            started = Time.now.to_f
            window.text = manual_wait_text if window
          elsif window && window.text != base_text
            window.text = base_text
          end

          return nil if Time.now.to_f - started >= AnilLanRework::TURN_TIMEOUT
          AnilLanRework.connection.tick
          AnilLanRework.connection.drain { |remote_packet| AnilLanRework::Router.route_packet(remote_packet) }
          flush_remote_party_refresh
          flush_remote_status_events
          Graphics.update
          Input.update
          window.update rescue nil
        end
      ensure
        window.dispose rescue nil
        viewport.dispose rescue nil
      end
    end

    def wait_for_remote_hp_event(idx_battler, hp_kind)
      started = Time.now.to_f
      loop do
        packet = extract_valid_remote_hp_event(idx_battler, hp_kind)
        return packet if packet
        return nil unless AnilLanRework.connected?

        if remote_manual_lock?
          started = Time.now.to_f
        end

        return nil if Time.now.to_f - started >= AnilLanRework::TURN_TIMEOUT
        AnilLanRework.connection.tick
        AnilLanRework.connection.drain { |remote_packet| AnilLanRework::Router.route_packet(remote_packet) }
        flush_remote_party_refresh
        flush_remote_status_events
        packet = extract_valid_remote_hp_event(idx_battler, hp_kind)
        return packet if packet
        if @active_context && !@active_context.pending_status_events.empty?
          AnilLanRework.log("battle hp wait skip by status battle_id=#{@active_context&.battle_id} battler=#{idx_battler} kind=#{hp_kind}")
          return :authoritative_none
        end
        Graphics.update
        Input.update rescue nil
      end
    end

    def wait_for_remote_foe_turn
      started = Time.now.to_f
      base_text = "Sincronizando inimigos..."
      viewport, window = build_wait_window(base_text)
      loop do
        packet = next_remote_foe_turn
        return packet if packet
        return nil unless AnilLanRework.connected?

        if remote_manual_lock?
          started = Time.now.to_f
          window.text = manual_wait_text if window
        elsif window && window.text != base_text
          window.text = base_text
        end

        return nil if Time.now.to_f - started >= AnilLanRework::TURN_TIMEOUT
        pump_network
        Graphics.update
        Input.update
        window.update rescue nil
      end
    ensure
      dispose_wait_window(viewport, window)
    end

    def wait_for_remote_called_move(idx_battler)
      started = Time.now.to_f
      loop do
        packet = next_remote_called_move(idx_battler)
        return packet if packet
        return nil unless AnilLanRework.connected?

        if remote_manual_lock?
          started = Time.now.to_f
        end

        return nil if Time.now.to_f - started >= AnilLanRework::TURN_TIMEOUT
        pump_network
        flush_remote_party_refresh
        flush_remote_status_events
        consume_remote_text_steps(@active_context)
        Graphics.update rescue nil
        Input.update rescue nil
      end
    end

    def wait_for_remote_capture_result(idx_battler)
      started = Time.now.to_f
      loop do
        packet = next_remote_capture_result(idx_battler)
        return packet if packet
        return nil unless AnilLanRework.connected?

        if remote_manual_lock?
          started = Time.now.to_f
        end

        return nil if Time.now.to_f - started >= AnilLanRework::TURN_TIMEOUT
        pump_network
        flush_remote_party_refresh
        flush_remote_status_events
        consume_remote_text_steps(@active_context)
        Graphics.update rescue nil
        Input.update rescue nil
      end
    end

    def coop_slots_for(battle)
      ally_indices = battle.battlers.compact.map(&:index).select do |slot|
        !(battle.opposes?(slot) rescue true)
      end
      ally_indices = ally_indices.sort
      if @active_context && @active_context.mode == :coop && ally_indices.length >= 2
        # In the local battle view, this client's active battler is always rendered
        # in the first ally slot, while the injected partner occupies the second.
        local_slot = ally_indices.first
        remote_slot = ally_indices[1]
        return [local_slot, remote_slot]
      end

      local_slot = ally_indices.find { |slot| battle.pbOwnedByPlayer?(slot) rescue false }
      local_slot ||= begin
        battle.pbOwnedByPlayer?(0) ? 0 : 2
      rescue
        [0, 2].find { |slot| battle.pbOwnedByPlayer?(slot) rescue false } || ally_indices.first || 0
      end
      remote_slot = ally_indices.find { |slot| slot != local_slot }
      [local_slot, remote_slot]
    end

    def translate_coop_battler_index(index, from_client_index, to_client_index, battle = nil)
      idx = index.to_i
      return idx if from_client_index.to_i == to_client_index.to_i

      ally_indices = if battle
        battle.battlers.compact.map(&:index).select { |slot| !(battle.opposes?(slot) rescue true) }.sort
      else
        [0, 2]
      end
      return idx unless ally_indices.length >= 2 && ally_indices.include?(idx)

      ally_indices.find { |slot| slot != idx } || idx
    rescue
      idx
    end

    def translate_remote_battler_index(index, from_client_index = nil, battle = nil)
      idx = index.to_i
      ctx = @active_context
      return idx unless ctx

      sender_client_index = if from_client_index.nil?
        ctx.client_index.to_i == 0 ? 1 : 0
      else
        from_client_index.to_i
      end

      case ctx.mode
      when :coop
        translate_coop_battler_index(idx, sender_client_index, ctx.client_index.to_i, battle || ctx.battle)
      when :pvp
        return idx if sender_client_index == ctx.client_index.to_i
        AnilLanRework::CableOrder.flip_index(idx)
      else
        idx
      end
    rescue
      idx
    end

    def coop_slots_debug(battle)
      battle.battlers.compact.map do |battler|
        idx = battler.index
        side = (battle.opposes?(idx) rescue false) ? "foe" : ((battle.pbOwnedByPlayer?(idx) rescue false) ? "player" : "partner")
        name = (battler.pokemon&.name || battler.name rescue "?").to_s
        "#{idx}:#{side}:#{name}"
      end.join(", ")
    rescue
      ""
    end

    def coop_initiator_slot_for(battle)
      ctx = @active_context
      return nil unless ctx && ctx.mode == :coop
      local_slot, remote_slot = coop_slots_for(battle)
      return nil if local_slot.nil? || remote_slot.nil?
      ctx.client_index.to_i == 0 ? local_slot : remote_slot
    rescue
      nil
    end

    def coop_non_initiator_slot_for(battle)
      ctx = @active_context
      return nil unless ctx && ctx.mode == :coop
      local_slot, remote_slot = coop_slots_for(battle)
      return nil if local_slot.nil? || remote_slot.nil?
      ctx.client_index.to_i == 0 ? remote_slot : local_slot
    rescue
      nil
    end

    def local_battler_for_called_move?(battle, idx_battler)
      ctx = @active_context
      return false unless ctx && battle
      idx = idx_battler.to_i
      if ctx.mode == :coop
        is_foe = begin
          battle.opposes?(idx)
        rescue
          false
        end
        if is_foe
          return ctx.client_index.to_i == 0
        end
        local_slot, _remote_slot = coop_slots_for(battle)
        return idx == local_slot.to_i
      end
      battle.pbOwnedByPlayer?(idx) rescue false
    rescue
      false
    end

    def coop_target_identity_for(battle, idx_target)
      initiator_slot = coop_initiator_slot_for(battle)
      partner_slot = coop_non_initiator_slot_for(battle)
      return "coop_initiator" if !initiator_slot.nil? && idx_target.to_i == initiator_slot
      return "coop_partner" if !partner_slot.nil? && idx_target.to_i == partner_slot
      nil
    rescue
      nil
    end

    def coop_party_start_for(battle, idx_battler)
      ctx = @active_context
      return 0 unless ctx && ctx.mode == :coop
      return 0 if battle.opposes?(idx_battler) rescue true
      local_slot, remote_slot = coop_slots_for(battle)
      return 0 if idx_battler == local_slot
      return Array($player&.party).length if idx_battler == remote_slot
      0
    rescue
      0
    end

    def coop_relative_party_index_for(battle, idx_battler, idx_party)
      idx_party.to_i - coop_party_start_for(battle, idx_battler).to_i
    rescue
      idx_party.to_i
    end

    def coop_absolute_party_index_for(battle, idx_battler, idx_party)
      coop_party_start_for(battle, idx_battler).to_i + idx_party.to_i
    rescue
      idx_party.to_i
    end

    def serialize_coop_item_target(battle, idx_battler, battle_use, raw_target)
      return nil if raw_target.nil?
      case battle_use.to_i
      when 1, 2, 3
        if @active_context&.mode == :coop && !(battle.opposes?(idx_battler) rescue false)
          return {
            "kind"  => "party_relative",
            "index" => coop_relative_party_index_for(battle, idx_battler, raw_target)
          }
        end
        return raw_target.to_i
      when 4
        return serialize_remote_target(battle, idx_battler, raw_target)
      when 5
        idx = raw_target.to_i
        return idx if idx < 0
        return serialize_remote_target(battle, idx_battler, raw_target)
      else
        return raw_target.to_i
      end
    rescue
      raw_target
    end

    def resolve_coop_item_target(battle, idx_battler, battle_use, raw_target)
      return nil if raw_target.nil?
      case battle_use.to_i
      when 1, 2, 3
        if raw_target.is_a?(Hash) && raw_target["kind"].to_s == "party_relative"
          return coop_absolute_party_index_for(battle, idx_battler, raw_target["index"])
        end
        return raw_target.to_i
      when 4, 5
        return raw_target.to_i unless raw_target.is_a?(Hash)
        return resolve_remote_target(battle, idx_battler, raw_target)
      else
        return raw_target.to_i unless raw_target.is_a?(Hash)
        return resolve_remote_target(battle, idx_battler, raw_target)
      end
    rescue
      raw_target.is_a?(Hash) ? nil : raw_target.to_i
    end

    def serialize_coop_choice(battle, idx_battler)
      choice = battle.choices[idx_battler]
      return { "kind" => "None" } if !choice || choice[0] == :None
      if choice[0] == :UseMove
        target_index = normalized_choice_target_for_move(battle, idx_battler, choice[1].to_i, choice[3])
        if !target_index.nil? && target_index >= 0 && choice[3] != target_index
          battle.pbRegisterTarget(idx_battler, target_index) rescue nil
        end
        return {
          "kind"       => "UseMove",
          "move_index" => choice[1].to_i,
          "choice_idx" => choice[1].to_i,
          "target"     => serialize_remote_target(battle, idx_battler, target_index)
        }
      elsif choice[0] == :SwitchOut
        switch_index = choice[1].to_i
        switch_relative = if (@active_context&.mode == :coop) && !(battle.opposes?(idx_battler) rescue false)
          coop_relative_party_index_for(battle, idx_battler, switch_index)
        end
        return {
          "kind"            => "SwitchOut",
          "switch_index"    => switch_index,
          "switch_relative" => switch_relative,
          "choice_idx"      => switch_index
        }
      elsif choice[0] == :UseItem
        item_id = choice[1]
        battle_use = begin
          GameData::Item.get(item_id).battle_use
        rescue
          0
        end
        return {
          "kind"       => "UseItem",
          "item"       => item_id.to_s,
          "battle_use" => battle_use.to_i,
          "target"     => serialize_coop_item_target(battle, idx_battler, battle_use, choice[2]),
          "move_index" => choice[3]
        }
      end
      { "kind" => choice[0].to_s }
    end

    def serialize_remote_target(battle, idx_battler, target_index)
      return nil if target_index.nil?
      if target_index.is_a?(String)
        raw_target = target_index.strip
        return nil if raw_target.empty?
        return nil if raw_target !~ /\A-?\d+\z/
        idx = raw_target.to_i
      else
        idx = target_index.to_i
      end
      return nil if idx < 0
      return { "kind" => "self" } if idx == idx_battler
      if (@active_context&.mode == :coop) && (battle.opposes?(idx_battler) rescue false) &&
         (battle.opposes?(idx, idx_battler) rescue false)
        coop_kind = coop_target_identity_for(battle, idx)
        return { "kind" => coop_kind } if coop_kind
      end
      if (@active_context&.mode == :coop) && (battle.opposes?(idx, idx_battler) rescue false)
        return { "kind" => "coop_foe_index", "index" => idx }
      end
      if !battle.opposes?(idx, idx_battler)
        allies = ally_indices_for(battle, idx_battler)
        slot = allies.index(idx)
        return slot ? { "kind" => "ally", "slot" => slot } : nil
      end
      opposing = battle.pbGetOpposingIndicesInOrder(idx_battler)
      slot = opposing.index(idx)
      result = slot ? { "kind" => "foe", "slot" => slot } : nil
      if @active_context&.mode == :pvp && battle.pbSideSize(0) == 3 && battle.pbSideSize(1) == 3
        AnilLanRework.log("pvp triple serialize target battle_id=#{@active_context&.battle_id} battler=#{idx_battler} target=#{idx} opposing=#{opposing.inspect} result=#{result.inspect}")
      end
      return result
    rescue
      nil
    end

    def serialize_coop_battler_reference(battle, idx_battler)
      idx = idx_battler.to_i
      return { "kind" => "absolute", "index" => idx } unless @active_context&.mode == :coop && battle
      coop_kind = coop_target_identity_for(battle, idx)
      return { "kind" => coop_kind } if coop_kind
      if (battle.opposes?(idx) rescue false)
        return { "kind" => "coop_foe_index", "index" => idx }
      end
      { "kind" => "absolute", "index" => idx }
    rescue
      { "kind" => "absolute", "index" => idx_battler.to_i }
    end

    def resolve_coop_battler_reference(battle, reference, fallback = nil)
      return fallback if reference.nil?
      return fallback unless reference.is_a?(Hash)
      case reference["kind"].to_s
      when "absolute"
        reference["index"].to_i
      when "coop_initiator"
        coop_initiator_slot_for(battle)
      when "coop_partner"
        coop_non_initiator_slot_for(battle)
      when "coop_foe_index"
        reference["index"].to_i
      else
        fallback
      end
    rescue
      fallback
    end

    def resolve_remote_target(battle, idx_battler, target)
      return nil if target.nil?
      return target.to_i unless target.is_a?(Hash)
      result = case target["kind"].to_s
               when "absolute"
                 target["index"].to_i
               when "self"
                 idx_battler
               when "coop_initiator"
                 coop_initiator_slot_for(battle)
               when "coop_partner"
                 coop_non_initiator_slot_for(battle)
               when "coop_foe_index"
                 target["index"].to_i
               when "ally"
                 allies = ally_indices_for(battle, idx_battler)
                 allies[target["slot"].to_i]
               when "foe"
                 opposing = battle.pbGetOpposingIndicesInOrder(idx_battler)
                 opposing[target["slot"].to_i]
               else
                 nil
               end
      if @active_context&.mode == :pvp && battle.pbSideSize(0) == 3 && battle.pbSideSize(1) == 3
        AnilLanRework.log("pvp triple resolve target battle_id=#{@active_context&.battle_id} battler=#{idx_battler} target=#{target.inspect} result=#{result.inspect}")
      end
      result
    rescue
      nil
    end

    def normalize_target_index_value(target)
      return nil if target.nil?
      return target.index if target.respond_to?(:index)
      if target.is_a?(String)
        stripped = target.strip
        return nil if stripped.empty?
        return nil if stripped !~ /\A-?\d+\z/
        return stripped.to_i
      end
      target.to_i
    rescue
      nil
    end

    def normalized_choice_target_for_move(battle, idx_battler, move_index, raw_target)
      battler = battle.battlers[idx_battler] rescue nil
      move = begin
        registered_move = battle.choices[idx_battler][2] rescue nil
        registered_move || battler&.moves&.[](move_index)
      rescue
        battler&.moves&.[](move_index)
      end
      target_data = move&.pbTarget(battler)
      target_index = normalize_target_index_value(raw_target)
      return target_index if target_data.nil?
      return target_index if target_data.num_targets.to_i <= 0
      if !target_index.nil? && target_index >= 0 &&
         (battle.pbMoveCanTarget?(idx_battler, target_index, target_data) rescue false)
        return target_index
      end
      fallback_target = battle.battlers.compact.map(&:index).find do |candidate|
        battle.pbMoveCanTarget?(idx_battler, candidate, target_data) rescue false
      end
      if fallback_target && @active_context&.mode == :pvp
        AnilLanRework.log(
          "local move target normalized battle_id=#{@active_context&.battle_id} battler=#{idx_battler} move=#{move_index} " \
          "raw=#{raw_target.inspect} normalized=#{fallback_target}"
        )
      end
      fallback_target
    rescue => e
      AnilLanRework.log("normalized_choice_target_for_move error #{e.class}: #{e.message}")
      normalize_target_index_value(raw_target)
    end

    def resolved_remote_target_for_action(battle, idx_battler, action, move_index)
      target_index = resolve_remote_target(battle, idx_battler, action["target"])
      battler = battle.battlers[idx_battler] rescue nil
      move = battler&.moves&.[](move_index)
      target_data = begin
        registered_move = battle.choices[idx_battler][2] rescue nil
        registered_move ? registered_move.pbTarget(battler) : move&.pbTarget(battler)
      rescue
        move&.pbTarget(battler)
      end
      return target_index if target_data.nil?
      return target_index if target_data.num_targets.to_i <= 0
      if !target_index.nil? && target_index >= 0 &&
         (battle.pbMoveCanTarget?(idx_battler, target_index, target_data) rescue false)
        return target_index
      end
      fallback_target = battle.battlers.compact.map(&:index).find do |candidate|
        battle.pbMoveCanTarget?(idx_battler, candidate, target_data) rescue false
      end
      if fallback_target
        AnilLanRework.log(
          "remote move target fallback battle_id=#{@active_context&.battle_id} battler=#{idx_battler} move=#{move_index} " \
          "target_raw=#{action['target'].inspect} translated=#{target_index.inspect} fallback=#{fallback_target}"
        )
      end
      fallback_target
    rescue => e
      AnilLanRework.log("resolved_remote_target_for_action error #{e.class}: #{e.message}")
      nil
    end

    def ally_indices_for(battle, idx_battler)
      allies = []
      battle.battlers.each do |battler|
        next if !battler
        ally_index = battler.index
        next if ally_index == idx_battler
        next if battle.opposes?(ally_index, idx_battler)
        allies << ally_index
      end
      allies
    end

    def apply_remote_action(battle, idx_battler, action)
      fallback = proc do
        battle_ai = battle.instance_variable_get(:@battleAI) rescue nil
        if battle_ai && battle_ai.respond_to?(:anil_rework_original_pbDefaultChooseEnemyCommand)
          battle_ai.send(:anil_rework_original_pbDefaultChooseEnemyCommand, idx_battler) rescue nil
        else
          battle.pbAutoChooseMove(idx_battler) rescue nil
        end
      end
      return fallback.call unless action.is_a?(Hash)
      if (@active_context&.mode == :coop) && action["__anil_rng"].is_a?(Hash)
        @active_context.rng.restore(action["__anil_rng"]) if @active_context&.rng
      end
      case action["kind"].to_s
      when "", "None"
        return
      when "UseMove"
        move_index = (action["move_index"] || action["choice_idx"]).to_i
        if battle.pbRegisterMove(idx_battler, move_index, false)
          target_index = resolved_remote_target_for_action(battle, idx_battler, action, move_index)
          AnilLanRework.log("remote move choice battle_id=#{@active_context&.battle_id} battler=#{idx_battler} move=#{move_index} target_raw=#{action['target'].inspect} translated=#{target_index.inspect}") if @active_context&.mode == :coop
          battle.pbRegisterTarget(idx_battler, target_index) if !target_index.nil? && target_index >= 0
        else
          AnilLanRework.log("invalid remote move battle_id=#{@active_context&.battle_id} battler=#{idx_battler} move=#{move_index}")
          fallback.call
        end
      when "SwitchOut"
        raw_switch_index = (action["switch_index"] || action["choice_idx"])
        switch_index = if (@active_context&.mode == :coop) && !(battle.opposes?(idx_battler) rescue false) &&
                          action.key?("switch_relative")
          coop_absolute_party_index_for(battle, idx_battler, action["switch_relative"])
        else
          raw_switch_index.to_i
        end
        if !(battle.pbRegisterSwitch(idx_battler, switch_index) rescue false)
          AnilLanRework.log("invalid remote switch battle_id=#{@active_context&.battle_id} battler=#{idx_battler} raw=#{raw_switch_index.inspect} relative=#{action['switch_relative'].inspect} translated=#{switch_index}")
          fallback.call
        end
      when "UseItem"
        item_id = action["item"]
        item_id = item_id.to_sym if item_id.respond_to?(:to_sym)
        battle_use = action["battle_use"].to_i
        target_index = resolve_coop_item_target(battle, idx_battler, battle_use, action["target"])
        move_index = action["move_index"]
        if register_remote_item_choice(battle, idx_battler, item_id, target_index, move_index)
          AnilLanRework.log(
            "remote item choice patched battle_id=#{@active_context&.battle_id} " \
            "battler=#{idx_battler} item=#{item_id} battle_use=#{battle_use} " \
            "target_raw=#{action['target'].inspect} target=#{target_index.inspect}"
          )
        else
          AnilLanRework.log("invalid remote item battle_id=#{@active_context&.battle_id} battler=#{idx_battler} item=#{item_id}")
          fallback.call
        end
      else
        fallback.call
      end
    end

    def register_remote_item_choice(battle, idx_battler, item, idx_target = nil, idx_move = nil)
      choices = battle.instance_variable_get(:@choices)
      return false unless choices
      choices[idx_battler] ||= []
      choices[idx_battler][0] = :UseItem
      choices[idx_battler][1] = item
      choices[idx_battler][2] = idx_target
      choices[idx_battler][3] = idx_move
      true
    rescue
      false
    end

    def on_party_sync(peer_id, party_blob)
      ctx = @active_context
      return unless ctx
      return unless ctx.partner_id.to_s == peer_id.to_s
      if ctx.mode == :pvp
        AnilLanRework.log("ignore standalone party_sync during pvp battle_id=#{ctx.battle_id} peer=#{peer_id}")
        return
      end
      apply_remote_party_sync(Array(party_blob))
    end

    def apply_remote_party_sync(party_blob)
      ctx = @active_context
      return unless ctx
      party = nil
      if ctx.mode == :pvp
        party = ctx.foe_party
      elsif ctx.mode == :coop
        peer = AnilLanRework.players[ctx.partner_id.to_s] rescue nil
        peer.party_blob = Array(party_blob) if peer
        party = Array($PokemonGlobal&.partner && $PokemonGlobal.partner[3])
        if party.empty? && peer
          hydrated_party = AnilLanRework::Serializer.deserialize_party(peer.party_blob)
          if $PokemonGlobal&.partner
            $PokemonGlobal.partner[3] = hydrated_party
            party = Array($PokemonGlobal.partner[3])
          else
            party = hydrated_party
          end
        end
      end
      return unless party.is_a?(Array)
      Array(party_blob).each_with_index do |blob, party_index|
        next if blob.nil?
        updated = if party[party_index]
                    AnilLanRework::Serializer.deserialize_pokemon(blob, party[party_index])
                  else
                    AnilLanRework::Serializer.deserialize_pokemon(blob)
                  end
        party[party_index] = updated if updated
      end
      ctx.pending_party_refresh = true
      refresh_remote_party_battlers
    end

    def queue_outbound_party_sync
      ctx = @active_context
      return unless ctx && [:pvp, :coop].include?(ctx.mode)
      local_party = if ctx.mode == :pvp
        active_pvp_party(ctx)
      else
        $player.party
      end
      ctx.outbound_party_sync = AnilLanRework::Serializer.serialize_party(local_party)
      AnilLanRework::TradeSync.send_party_sync if AnilLanRework.connected?
      AnilLanRework.log("queue_outbound_party_sync battle_id=#{ctx.battle_id} mode=#{ctx.mode} size=#{Array(ctx.outbound_party_sync).length} party=#{party_species_names(local_party).inspect}")
    rescue => e
      AnilLanRework.log("queue_outbound_party_sync error #{e}")
    end

    def consume_outbound_party_sync
      ctx = @active_context
      return nil unless ctx
      payload = ctx.outbound_party_sync
      ctx.outbound_party_sync = nil if payload
      payload
    end

    def battle_party_sync_payload
      ctx = @active_context
      return nil unless ctx && [:pvp, :coop].include?(ctx.mode)
      consume_outbound_party_sync
    rescue
      nil
    end

    def apply_embedded_party_sync(packet)
      return unless packet.is_a?(Hash)
      party_blob = packet["party_sync"]
      return if party_blob.nil?
      apply_remote_party_sync(Array(party_blob))
    end

    def extract_effect_entry_value(entries, effect_id)
      Array(entries).each do |entry|
        next unless entry.is_a?(Hash)
        next unless entry["id"].to_i == effect_id.to_i
        return entry["value"]
      end
      nil
    end

    def sync_battler_status_fields(battler, status_id, status_count, toxic_counter = nil)
      return unless battler
      status_id = nil if status_id.to_s.empty?
      status_id = status_id.to_sym if status_id && status_id.respond_to?(:to_sym)
      status_count = status_count.to_i
      current_toxic = begin
        battler.effects[PBEffects::Toxic].to_i
      rescue
        0
      end
      toxic_counter = current_toxic if toxic_counter.nil?

      if status_id.nil? || status_id == :NONE
        battler.instance_variable_set(:@status, :NONE)
        battler.instance_variable_set(:@statusCount, 0)
        battler.effects[PBEffects::Toxic] = 0 rescue nil
        if battler.pokemon
          battler.pokemon.heal_status rescue nil
          battler.pokemon.statusCount = 0 rescue nil
        end
      else
        battler.instance_variable_set(:@statusCount, status_count)
        battler.instance_variable_set(:@status, status_id)
        if battler.pokemon
          battler.pokemon.status = status_id rescue nil
          battler.pokemon.statusCount = status_count rescue nil
        end
        if status_id == :POISON && status_count > 0
          battler.effects[PBEffects::Toxic] = [toxic_counter.to_i, 0].max rescue nil
        else
          battler.effects[PBEffects::Toxic] = 0 rescue nil
        end
      end
    rescue => e
      AnilLanRework.log("sync battler status fields error #{e.class}: #{e.message}")
    end

    def refresh_remote_party_battlers
      ctx = @active_context
      battle = ctx && ctx.battle
      return unless ctx && battle
      battle.battlers.each do |battler|
        next unless battler && battler.pokemon
        should_refresh = case ctx.mode
                         when :pvp
                           !battle.pbOwnedByPlayer?(battler.index)
                         when :coop
                           !battle.opposes?(battler.index) && !battle.pbOwnedByPlayer?(battler.index)
                         else
                           false
                         end
        next unless should_refresh
        sync_battler_status_fields(
          battler,
          battler.pokemon.status,
          battler.pokemon.statusCount
        )
        battler.refresh_moves rescue nil
        begin
          battler.pbUpdate(true)
        rescue
          battler.pbUpdate(false) rescue nil
        end
        battle.scene.pbRefreshOne(battler.index) rescue nil
      end
      battle.scene.pbRefresh rescue nil
      battle.scene.pbUpdate rescue nil
    end

    def flush_remote_party_refresh
      ctx = @active_context
      return unless ctx && ctx.pending_party_refresh
      ctx.pending_party_refresh = false
      refresh_remote_party_battlers
    end

    def apply_remote_status_to_battler(battler, packet)
      return unless battler
      status_id = packet["status"]
      status_id = nil if status_id.to_s.empty?
      status_id = status_id.to_sym if status_id && status_id.respond_to?(:to_sym)
      status_count = packet["status_count"].to_i
      toxic_counter = extract_effect_entry_value(packet["effects"], PBEffects::Toxic)
      old_status = (battler.status rescue nil)
      old_count = (battler.statusCount.to_i rescue 0)
      sync_battler_status_fields(battler, status_id, status_count, toxic_counter)
      AnilLanRework.log("battle apply status event battle_id=#{@active_context&.battle_id} battler=#{battler.index} remote_battler=#{packet['remote_battler']} old=#{old_status || 'NONE'}/#{old_count} new=#{status_id || 'NONE'}/#{status_count}")
    rescue => e
      AnilLanRework.log("battle apply status event error #{e.class}: #{e.message}")
    end

    def apply_remote_status_snapshot(battle, packet)
      sender_client_index = if packet.key?("sender_client_index")
        packet["sender_client_index"].to_i
      elsif @active_context
        @active_context.client_index.to_i == 0 ? 1 : 0
      else
        0
      end

      Array(packet["battlers"]).each do |entry|
        next unless entry.is_a?(Hash)
        remote_battler = entry["battler"].to_i
        local_battler = translate_snapshot_battler_index(remote_battler, sender_client_index, battle)
        battler = battle.battlers[local_battler] rescue nil
        next unless battler
        apply_remote_status_to_battler(battler, entry.merge("remote_battler" => remote_battler, "battler" => local_battler))
        apply_effect_entries_to_collection(battler.effects, :battler, entry["effects"], sender_client_index, battle, battler)
        battler.refresh_moves rescue nil
        begin
          battler.pbUpdate(true)
        rescue
          battler.pbUpdate(false) rescue nil
        end
        battle.scene.pbRefreshOne(battler.index) rescue nil
      end

      Array(packet["positions"]).each do |entry|
        next unless entry.is_a?(Hash)
        remote_position = entry["position"].to_i
        local_position = translate_snapshot_battler_index(remote_position, sender_client_index, battle)
        position = battle.positions[local_position] rescue nil
        next unless position
        apply_effect_entries_to_collection(position.effects, :position, entry["effects"], sender_client_index, battle)
      end

      Array(packet["sides"]).each do |entry|
        next unless entry.is_a?(Hash)
        side = battle.sides[entry["side"].to_i] rescue nil
        next unless side
        apply_effect_entries_to_collection(side.effects, :side, entry["effects"], sender_client_index, battle)
      end

      field_effects = packet.dig("field", "effects")
      apply_effect_entries_to_collection(battle.field.effects, :field, field_effects, sender_client_index, battle) if field_effects
      battle.scene.pbRefresh rescue nil
      battle.scene.pbUpdate rescue nil
    rescue => e
      AnilLanRework.log("coop apply status snapshot error #{e.class}: #{e.message}")
    end

    def apply_legacy_remote_status_packet(battle, packet)
      sender_client_index = if packet.key?("sender_client_index")
        packet["sender_client_index"].to_i
      elsif @active_context
        @active_context.client_index.to_i == 0 ? 1 : 0
      else
        0
      end

      Array(packet["statuses"]).each do |entry|
        next unless entry.is_a?(Hash)
        remote_battler = entry["battler"].to_i
        local_battler = translate_snapshot_battler_index(remote_battler, sender_client_index, battle)
        battler = battle.battlers[local_battler] rescue nil
        next unless battler
        apply_remote_status_to_battler(battler, entry.merge("remote_battler" => remote_battler, "battler" => local_battler))
        battle.scene.pbRefreshOne(battler.index) rescue nil
      end
      battle.scene.pbRefresh rescue nil
      battle.scene.pbUpdate rescue nil
    rescue => e
      AnilLanRework.log("coop apply legacy status packet error #{e.class}: #{e.message}")
    end

    def flush_remote_status_events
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
      battle.scene.pbRefresh rescue nil
      battle.scene.pbUpdate rescue nil
    end

    def sync_party_if_needed(before_blob, after_blob, force = false)
      ctx = @active_context
      return if !force && before_blob == after_blob
      return unless ctx && [:pvp, :coop].include?(ctx.mode) && AnilLanRework.connected?
      queue_outbound_party_sync
    end

    def store_incoming_invite(packet)
      @pending_invite = packet if packet.is_a?(Hash)
    end

    def receive_accept(packet)
      battle_id = packet["battle_id"].to_s
      original = @outgoing_invites.delete(battle_id)
      return unless original
      peer_id = packet["sender_id"].to_s
      peer = AnilLanRework.players[peer_id]
      peer.party_blob = Array(packet["party"]) if peer && packet["party"]
      pending_rules = normalize_duel_rules(original["rules"])
      local_party_blob = Array(original["selected_party"] || original["party"])
      foe_party_blob = Array(packet["selected_party"] || packet["party"])
      AnilLanRework.log("receive_accept battle_id=#{battle_id} rules=#{pending_rules.inspect} local_party=#{party_species_names(AnilLanRework::Serializer.deserialize_party(local_party_blob)).inspect} foe_party=#{party_species_names(AnilLanRework::Serializer.deserialize_party(foe_party_blob)).inspect}")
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
    end

    def receive_decline(packet)
      @outgoing_invites.delete(packet["battle_id"].to_s)
      message = if packet["reason"].to_s == "expired"
                  _INTL("O convite de batalha expirou.")
                else
                  _INTL("O pedido de duelo foi recusado.")
                end
      pbMessage(message) rescue nil
    end

    def expire_outgoing_invites
      return if @outgoing_invites.empty?
      now = Time.now.to_f
      expired = @outgoing_invites.select do |_battle_id, packet|
        now - packet["sent_at"].to_f >= AnilLanRework::BATTLE_INVITE_TIMEOUT
      end
      expired.each do |battle_id, packet|
        @outgoing_invites.delete(battle_id)
        next unless AnilLanRework.connected?
        AnilLanRework.connection.send_packet("battle_decline",
          "to_id"     => packet["to_id"],
          "battle_id" => battle_id,
          "reason"    => "expired"
        )
      end
    end

    def serialize_turn_bundle(battle)
      ctx = @active_context
      our_indices = battle.pbGetOpposingIndicesInOrder(1).reverse
      payload = {
        "battle_id" => ctx.battle_id,
        "turn"      => (battle.turnCount.to_i rescue 0),
        "rng"       => ctx.rng.snapshot,
        "mechanics" => serialize_mechanics(battle),
        "choices"   => our_indices.map { |idx| serialize_coop_choice(battle, idx) }
      }
      party_sync = battle_party_sync_payload
      payload["party_sync"] = party_sync if party_sync
      payload
    end

    def sync_pvp_turn_bundle(battle, reason = nil)
      ctx = @active_context
      return false unless battle && ctx && ctx.mode == :pvp && AnilLanRework.connected?
      AnilLanRework.log("pvp turn sync start battle_id=#{ctx.battle_id} reason=#{reason}") if reason
      payload = serialize_turn_bundle(battle)
      AnilLanRework.connection.send_packet("battle_turn", payload)
      packet = wait_for_remote_turn((battle.turnCount.to_i rescue 0))
      return false unless packet
      apply_remote_turn_to_battle(battle, packet)
      true
    end

    def serialize_mechanics(battle)
      out = {}
      out["mega"] = AnilLanRework::CableOrder.flip_index(battle.megaEvolution[0][0]) if battle.respond_to?(:megaEvolution)
      out["zmove"] = AnilLanRework::CableOrder.flip_index(battle.zMove[0][0]) if battle.respond_to?(:zMove)
      out["dynamax"] = AnilLanRework::CableOrder.flip_index(battle.dynamax[0][0]) if battle.respond_to?(:dynamax)
      out["tera"] = AnilLanRework::CableOrder.flip_index(battle.terastallize[0][0]) if battle.respond_to?(:terastallize)
      out
    end

    def serialize_choice_for_remote_view(battle, battler_index, target_order)
      serialize_coop_choice(battle, battler_index)
    end

    def queue_remote_turn(packet)
      return unless packet.is_a?(Hash)
      battle_id = packet["battle_id"].to_s
      if @active_context && battle_id == @active_context.battle_id
        apply_embedded_party_sync(packet)
        @active_context.pending_turns << packet
      else
        (@buffered_turns[battle_id] ||= []) << packet
      end
    end

    def queue_remote_switch(packet)
      return unless packet.is_a?(Hash)
      battle_id = packet["battle_id"].to_s
      if @active_context && battle_id == @active_context.battle_id
        apply_embedded_party_sync(packet)
        @active_context.pending_switches << packet
      else
        (@buffered_switches[battle_id] ||= []) << packet
      end
    end

    def queue_remote_forced_switch(packet)
      return unless packet.is_a?(Hash)
      battle_id = packet["battle_id"].to_s
      if @active_context && battle_id == @active_context.battle_id
        @active_context.pending_forced_switches << packet
      else
        (@buffered_forced_switches[battle_id] ||= []) << packet
      end
    end

    def next_remote_turn(expected_turn = nil)
      return nil unless @active_context
      return @active_context.pending_turns.shift if expected_turn.nil?
      idx = @active_context.pending_turns.index { |p| p["turn"].to_i == expected_turn.to_i }
      return @active_context.pending_turns.delete_at(idx) if idx
      nil
    end

    def next_remote_switch(expected_slot = nil)
      return nil unless @active_context
      return @active_context.pending_switches.shift if expected_slot.nil?
      index = @active_context.pending_switches.index { |packet| packet["slot"].to_i == expected_slot.to_i }
      index ? @active_context.pending_switches.delete_at(index) : nil
    end

    def next_remote_forced_switch(expected_idx = nil)
      return nil unless @active_context
      return @active_context.pending_forced_switches.shift if expected_idx.nil?
      index = @active_context.pending_forced_switches.index { |packet| packet["idxBattler"].to_i == expected_idx.to_i }
      index ? @active_context.pending_forced_switches.delete_at(index) : nil
    end

    def send_forced_switch_packet(idx_battler, idx_party)
      return unless @active_context && AnilLanRework.connected?
      AnilLanRework.log("battle send forced_switch battle_id=#{@active_context.battle_id} battler=#{idx_battler} party=#{idx_party}")
      AnilLanRework.connection.send_packet("battle_forced_switch",
        "to_id"      => @active_context.partner_id,
        "battle_id"  => @active_context.battle_id,
        "idxBattler" => idx_battler.to_i,
        "idxParty"   => idx_party.to_i
      )
    end

    def wait_for_remote_forced_switch(idx_battler)
      started = Time.now.to_f
      viewport, window = build_wait_window(wait_text_for_remote_switch)
      loop do
        pump_network
        packet = next_remote_forced_switch(idx_battler)
        if packet
          AnilLanRework.log("battle recv forced_switch battle_id=#{@active_context.battle_id} battler=#{idx_battler} party=#{packet['idxParty']}")
          return packet
        end
        return nil unless AnilLanRework.connected?
        return nil if Time.now.to_f - started >= AnilLanRework::TURN_TIMEOUT
        Graphics.update
        Input.update
        window.update rescue nil
      end
    ensure
      dispose_wait_window(viewport, window)
    end

    def wait_for_remote_turn
      started = Time.now.to_f
      base_text = wait_text_for_remote_turn
      viewport, window = build_wait_window(base_text)
      loop do
        pump_network
        flush_remote_party_refresh
        packet = next_remote_turn
        return packet if packet
        return nil unless AnilLanRework.connected?

        if remote_manual_lock?
          started = Time.now.to_f
          window.text = manual_wait_text if window
        elsif window && window.text != base_text
          window.text = base_text
        end

        return nil if Time.now.to_f - started >= AnilLanRework::TURN_TIMEOUT
        Graphics.update
        Input.update
        window.update rescue nil
      end
    ensure
      dispose_wait_window(viewport, window)
    end

    def wait_for_remote_switch(expected_slot = nil)
      started = Time.now.to_f
      base_text = wait_text_for_remote_switch
      viewport, window = build_wait_window(base_text)
      loop do
        pump_network
        flush_remote_party_refresh
        packet = next_remote_switch(expected_slot)
        return packet if packet
        return nil unless AnilLanRework.connected?

        if remote_manual_lock?
          started = Time.now.to_f
          window.text = manual_wait_text if window
        elsif window && window.text != base_text
          window.text = base_text
        end

        return nil if Time.now.to_f - started >= AnilLanRework::TURN_TIMEOUT
        Graphics.update
        Input.update
        window.update rescue nil
      end
    ensure
      dispose_wait_window(viewport, window)
    end

    def apply_remote_turn_to_battle(battle, packet)
      return unless packet.is_a?(Hash)
      return unless @active_context
      expected_turn = (battle.turnCount.to_i rescue 0)
      remote_turn = packet["turn"].to_i
      if packet.key?("turn") && remote_turn != expected_turn
        AnilLanRework.log("pvp remote turn mismatch battle_id=#{@active_context.battle_id} local_turn=#{expected_turn} remote_turn=#{remote_turn}")
      end
      @active_context.rng.restore(packet["rng"]) if packet["rng"].is_a?(Hash)
      apply_mechanics_to_battle(battle, packet["mechanics"])
      their_indices = battle.pbGetOpposingIndicesInOrder(0).reverse
      Array(packet["choices"]).each do |choice_hash|
        their_index = their_indices.shift
        break unless their_index
        apply_remote_action(battle, their_index, choice_hash)
      end
    end

    def apply_mechanics_to_battle(battle, mechanics)
      return unless mechanics.is_a?(Hash)
      battle.megaEvolution[1][0] = mechanics["mega"].to_i if mechanics.key?("mega") && battle.respond_to?(:megaEvolution)
      battle.zMove[1][0] = mechanics["zmove"].to_i if mechanics.key?("zmove") && battle.respond_to?(:zMove)
      battle.dynamax[1][0] = mechanics["dynamax"].to_i if mechanics.key?("dynamax") && battle.respond_to?(:dynamax)
      battle.terastallize[1][0] = mechanics["tera"].to_i if mechanics.key?("tera") && battle.respond_to?(:terastallize)
    end

    def apply_choice_to_battle(battle, battler_index, choice_hash)
      apply_remote_action(battle, battler_index, choice_hash)
    end

    def send_switch_choice(battle, idx_battler, idx_party)
      return unless @active_context && AnilLanRework.connected?
      slot = if @active_context.mode == :coop
        0
      else
        order = begin
          battle.pbGetOpposingIndicesInOrder(1).reverse
        rescue
          [idx_battler]
        end
        order.index(idx_battler) || 0
      end
      AnilLanRework.connection.send_packet("battle_switch",
        {
          "to_id"           => @active_context.partner_id,
          "battle_id"       => @active_context.battle_id,
          "slot"            => slot,
          "switch_index"    => idx_party.to_i,
          "switch_relative" => (@active_context.mode == :coop ? coop_relative_party_index_for(battle, idx_battler, idx_party) : nil)
        }.tap do |payload|
          party_sync = battle_party_sync_payload
          payload["party_sync"] = party_sync if party_sync
        end
      )
    end

    def update_pending_invite
      return unless @pending_invite
      return unless $scene.is_a?(Scene_Map)
      return if $game_temp&.message_window_showing

      invite    = @pending_invite
      @pending_invite = nil
      sender_id = invite["sender_id"].to_s
      peer      = AnilLanRework.players[sender_id]
      sender_name = peer && !peer.name.to_s.empty? ? peer.name.to_s : sender_id
      if invite["sent_at"] && (Time.now.to_f - invite["sent_at"].to_f) >= AnilLanRework::BATTLE_INVITE_TIMEOUT
        AnilLanRework.connection.send_packet("battle_decline",
          "to_id"     => sender_id,
          "battle_id" => invite["battle_id"].to_s,
          "reason"    => "expired"
        )
        pbMessage(_INTL("O convite de batalha expirou.")) rescue nil
        return
      end

      size         = invite["size"].to_i
      invite_rules = normalize_duel_rules(invite["rules"])

      return unless pbConfirmMessage(duel_invite_message(sender_name, size, invite_rules))

      peer.party_blob = Array(invite["party"]) if peer && invite["party"]
      host_selected_blob = Array(invite["selected_party"] || invite["party"])
      host_selected      = AnilLanRework::Serializer.deserialize_party(host_selected_blob)

      local_party = $player.party

      if custom_duel_rules?(invite_rules)
        response = prompt_custom_duel_response_sized(
          invite_rules,
          sender_name,
          host_selected,
          size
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

      local_party_blob = AnilLanRework::Serializer.serialize_party(local_party)
      AnilLanRework.log("accept_duel battle_id=#{invite['battle_id']} local=#{party_species_names(local_party).inspect} foe=#{party_species_names(host_selected).inspect}")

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
        :party        => host_selected_blob,
        :local_party  => local_party_blob
      }
    end

    def update_pending_start
      return unless @pending_start
      return unless $scene.is_a?(Scene_Map)
      return if $game_temp&.message_window_showing
      data = @pending_start

      if !AnilLanRework.host?
        if !data[:map_id_check]
          expected_peer_id = data[:peer_id].to_s
          expected_peer = AnilLanRework.players[expected_peer_id]
          if !expected_peer || expected_peer.map_id.to_i <= 0
            host_id = AnilLanRework.connection&.host_id.to_s
            expected_peer = AnilLanRework.players[host_id]
          end
          if expected_peer && expected_peer.map_id.to_i > 0
            data[:expected_map_id] = expected_peer.map_id.to_i
            data[:map_id_check] = true
            AnilLanRework.log("pvp start waiting for map transfer to map_id=#{expected_peer.map_id} peer_id=#{expected_peer_id}")
          end
        end

        if data[:expected_map_id]
          current_map = $game_map&.map_id.to_i
          expected_map = data[:expected_map_id].to_i
          AnilLanRework.suppress_peer_interaction!(20)
          return if current_map != expected_map
          return if $game_temp&.player_transferring
          AnilLanRework.log("pvp start map ok map_id=#{current_map}, proceeding")
        end
      end
      @pending_start = nil
      start_pvp_battle(data)
    end

    def start_pvp_battle(data)
      peer = AnilLanRework.players[data[:peer_id].to_s]
      foe_party = AnilLanRework::Serializer.deserialize_party(data[:party] || (peer && peer.party_blob))
      return if foe_party.empty?

      trainer_type = AnilLanRework.trainer_type_for_character(peer&.char_name, GameData::TrainerType.keys.first)
      trainer_name = (peer && !peer.name.to_s.empty?) ? peer.name.to_s : "Rival"
      foe_trainer = begin
        NPCTrainer.new(trainer_name, trainer_type)
      rescue
        Trainer.new(trainer_name, trainer_type)
      end
      foe_trainer.party = foe_party
      foe_trainer.multiplayer_skin = peer.char_name if peer && foe_trainer.respond_to?(:multiplayer_skin)
      local_rules = normalize_duel_rules(data[:rules])
      local_party_order = sanitize_party_order(local_rules["local_party_order"])
      local_party = party_from_order(local_party_order)
      local_party = party_from_blob(data[:local_party]) if local_party.empty?
      local_party = AnilLanRework::Serializer.deserialize_party(data[:local_party]) if local_party.empty?
      AnilLanRework.log("start_pvp_battle battle_id=#{data[:battle_id]} client_index=#{data[:client_index]} rules=#{normalize_duel_rules(data[:rules]).inspect} local_party=#{party_species_names(local_party).inspect} foe_party=#{party_species_names(foe_party).inspect}")

      activate_context(
        battle_id: data[:battle_id],
        mode: :pvp,
        client_index: data[:client_index],
        partner_id: data[:peer_id],
        seed: data[:seed],
        rules: data[:rules],
        foe_party: foe_trainer.party,
        local_party_blob: data[:local_party],
        local_party_order: local_party_order
      )
      prepare_local_pvp_party!(data[:battle_id], local_party)

      battle_style = duel_style_from_rules(data[:rules], data[:size])
      setBattleRule(battle_style) rescue nil
      setBattleRule("nopartner") rescue nil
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
      pbMessage(_INTL("O duelo online foi cancelado porque este mapa/interior nao tem posicoes validas para esse tipo de batalha.")) rescue nil
    end

    def prepare_local_pvp_party!(battle_id, local_party)
      local_party = Array(local_party).compact
      return if local_party.empty?
      return unless defined?($player) && $player && $player.respond_to?(:party=)
      return if @pvp_party_backup && @pvp_party_backup_battle_id.to_s == battle_id.to_s
      @pvp_party_backup = Array($player.party)
      @pvp_party_backup_battle_id = battle_id.to_s
      $player.party = local_party
      AnilLanRework.log("prepare_local_pvp_party battle_id=#{battle_id} size=#{local_party.length} party=#{party_species_names(local_party).inspect}")
    rescue => e
      AnilLanRework.log("prepare_local_pvp_party error #{e}")
    end

    def restore_local_pvp_party!(reason = nil)
      backup = @pvp_party_backup
      return unless backup
      return unless defined?($player) && $player && $player.respond_to?(:party=)
      $player.party = backup
      AnilLanRework.log("restore_local_pvp_party reason=#{reason} size=#{backup.length}") if reason
    rescue => e
      AnilLanRework.log("restore_local_pvp_party error #{e}")
    ensure
      @pvp_party_backup = nil
      @pvp_party_backup_battle_id = nil
    end
  end
end

module AnilLanRework
  module MailboxSync
    @worker = nil
    @boot_attempted = false

    class << self
      attr_accessor :worker
      attr_accessor :boot_attempted
    end

    module_function

    def player_config_path
      if defined?(Scene_MultiplayerLobby_Rework::PLAYER_CFG)
        Scene_MultiplayerLobby_Rework::PLAYER_CFG
      else
        "multiplayer_player.txt"
      end
    end

    def read_cfg_value(file, key)
      return "" unless File.exist?(file)
      File.readlines(file, encoding: "UTF-8").each do |line|
        parts = line.strip.split("=", 2)
        return parts[1].to_s.strip if parts.size == 2 && parts[0].to_s.strip == key.to_s
      end
      ""
    rescue
      ""
    end

    def current_player_internal_id
      raw_id = read_cfg_value(player_config_path, "id")
      return "" if raw_id.empty?
      AnilLanRework.resolve_internal_id(raw_id)
    rescue
      ""
    end

    def apply_results(results)
      total = 0
      Array(results).each do |row|
        next unless row.is_a?(Hash)
        amount = row["amount"].to_i
        next if amount <= 0
        $player.money += amount
        total += amount
        host_name = row["host_name"].to_s
        host_name = row["last_ip"].to_s if host_name.empty?
        AnilLanRework::PlayerMarket.pending_messages << AnilLanRework.ui_format(
          "Recebeste ${1} da sessao guardada {2}.",
          amount,
          host_name
        )
      end
      AnilLanRework::PlayerMarket.save_game if total > 0
      total
    rescue => e
      AnilLanRework.log("mailbox apply results error #{e.class}: #{e.message}")
      0
    end

    def start_background_sync(force: false)
      return if AnilLanRework.connected?
      return if @worker&.alive?
      return if @boot_attempted && !force
      player_id = current_player_internal_id
      sessions = AnilLanRework::RememberedSessions.load_entries
      @boot_attempted = true
      return if player_id.empty? || sessions.empty?
      @worker = Thread.new(player_id, sessions) do |resolved_id, entries|
        results = []
        entries.each do |entry|
          packet = AnilLanRework::RememberedSessions.pull_saved_payout(entry, resolved_id)
          next unless packet.is_a?(Hash) && packet["ok"] == true
          amount = packet["amount"].to_i
          next if amount <= 0
          results << {
            "host_id"   => entry["host_id"].to_s,
            "host_name" => packet["host_name"].to_s.empty? ? entry["host_name"].to_s : packet["host_name"].to_s,
            "last_ip"   => entry["last_ip"].to_s,
            "amount"    => amount
          }
        end
        results
      end
    rescue => e
      AnilLanRework.log("mailbox background sync error #{e.class}: #{e.message}")
    end

    def update
      start_background_sync if !@boot_attempted && $scene.is_a?(Scene_Map) && !$game_temp&.in_battle
      return unless @worker
      return if @worker.alive?
      results = @worker.value rescue []
      @worker = nil
      apply_results(results)
    rescue => e
      AnilLanRework.log("mailbox update error #{e.class}: #{e.message}")
      @worker = nil
    end
  end
end

module AnilLanRework
  module TradeSync
    Session = Struct.new(:peer_id, :phase, :local_index, :remote_index, :local_confirmed, :remote_confirmed, :outgoing)

    @pending_invite = nil
    @session = nil

    class << self
      attr_accessor :pending_invite
      attr_accessor :session
    end

    module_function

    def busy?
      !@session.nil?
    end

    def send_party_sync(to_id = nil)
      return unless AnilLanRework.connected?
      return unless defined?($player) && $player
      payload = {
        "party" => AnilLanRework::Serializer.serialize_party($player.party)
      }
      payload["to_id"] = to_id if to_id
      AnilLanRework.connection.send_packet("party_sync", payload)
    rescue => e
      AnilLanRework.log("party_sync error #{e}")
    end

    def request_trade(peer)
      return unless peer.is_a?(AnilLanRework::RemotePeer)
      return if busy?
      session = Session.new(peer.internal_id.to_s, :await_accept, nil, nil, false, false, true)
      @session = session
      AnilLanRework.connection.send_packet("trade_invite",
        "to_id" => peer.internal_id,
        "party" => AnilLanRework::Serializer.serialize_party($player.party)
      )
    end

    def peer_for(session = @session)
      return nil unless session
      AnilLanRework.players[session.peer_id.to_s]
    end

    def clear_session(message = nil)
      @session = nil
      @pending_invite = nil if @pending_invite && !busy?
      pbMessage(message) if message && !message.to_s.empty?
    rescue
      @session = nil
      @pending_invite = nil
    end

    def ensure_scene_ready?
      $scene.is_a?(Scene_Map) && !($game_temp&.message_window_showing) && !(pbMapInterpreterRunning? rescue false)
    end

    def on_packet(packet)
      case packet["type"]
      when "party_sync"
        update_peer_party(packet)
      when "trade_invite"
        receive_invite(packet)
      when "trade_accept"
        receive_accept(packet)
      when "trade_pick"
        receive_pick(packet)
      when "trade_confirm"
        receive_confirm(packet)
      when "trade_cancel"
        receive_cancel(packet)
      end
    end

    def update_peer_party(packet)
      peer_id = (packet["sender_id"] || packet["internal_id"] || packet["peer_id"]).to_s
      return if peer_id.empty? || peer_id == AnilLanRework.self_internal_id
      peer = (AnilLanRework.players[peer_id] ||= AnilLanRework::RemotePeer.new)
      peer.internal_id = peer_id
      peer.party_blob = Array(packet["party"])
      AnilLanRework::BattleSync.on_party_sync(peer_id, peer.party_blob)
    end

    def receive_invite(packet)
      if busy?
        AnilLanRework.connection.send_packet("trade_cancel",
          "to_id" => packet["sender_id"].to_s,
          "reason" => "busy"
        )
        return
      end
      @pending_invite = packet
    end

    def receive_accept(packet)
      return unless @session && @session.peer_id.to_s == packet["sender_id"].to_s
      peer = peer_for
      peer.party_blob = Array(packet["party"]) if peer && packet["party"]
      @session.phase = :choose_local
    end

    def receive_pick(packet)
      return unless @session && @session.peer_id.to_s == packet["sender_id"].to_s
      peer = peer_for
      peer.party_blob = Array(packet["party"]) if peer && packet["party"]
      @session.remote_index = packet["idx"].to_i
      @session.phase = :confirm if @session.local_index && @session.remote_index
    end

    def receive_confirm(packet)
      return unless @session && @session.peer_id.to_s == packet["sender_id"].to_s
      if packet["status"].to_s == "accepted"
        @session.remote_confirmed = true
        @session.phase = :execute if @session.local_confirmed
      else
        clear_session(_INTL("A troca foi cancelada pelo outro jogador."))
      end
    end

    def receive_cancel(packet)
      invite_sender = @pending_invite && @pending_invite["sender_id"].to_s
      return unless (@session && @session.peer_id.to_s == packet["sender_id"].to_s) || invite_sender == packet["sender_id"].to_s
      clear_session(_INTL("A troca foi cancelada."))
    end

    def update_pending
      if @pending_invite && ensure_scene_ready?
        handle_pending_invite
      end
      return unless @session && ensure_scene_ready?
      case @session.phase
      when :choose_local
        choose_local_pokemon
      when :confirm
        confirm_trade
      when :execute
        execute_trade
      end
    end

    def handle_pending_invite
      invite = @pending_invite
      @pending_invite = nil
      sender_id = invite["sender_id"].to_s
      peer = AnilLanRework.players[sender_id]
      sender_name = peer && !peer.name.to_s.empty? ? peer.name.to_s : sender_id
      if pbConfirmMessage(AnilLanRework.ui_format("{1} quer trocar Pokemon contigo. Aceitar?", sender_name))
        session = Session.new(sender_id, :choose_local, nil, nil, false, false, false)
        @session = session
        peer.party_blob = Array(invite["party"]) if peer && invite["party"]
        AnilLanRework.connection.send_packet("trade_accept",
          "to_id" => sender_id,
          "party" => AnilLanRework::Serializer.serialize_party($player.party)
        )
      else
        AnilLanRework.connection.send_packet("trade_cancel",
          "to_id" => sender_id,
          "reason" => "declined"
        )
      end
    end

    def choose_local_pokemon
      session = @session
      return unless session
      chosen_idx = -1
      pbFadeOutIn do
        scene = PokemonParty_Scene.new
        screen = PokemonPartyScreen.new(scene, $player.party)
        screen.pbStartScene(_INTL("Escolha o Pokemon para trocar"), false)
        chosen_idx = screen.pbChoosePokemon
        screen.pbEndScene
      end
      if chosen_idx.nil? || chosen_idx.to_i < 0
        AnilLanRework.connection.send_packet("trade_cancel",
          "to_id" => session.peer_id,
          "reason" => "choose_cancel"
        )
        clear_session
        return
      end
      session.local_index = chosen_idx.to_i
      AnilLanRework.connection.send_packet("trade_pick",
        "to_id" => session.peer_id,
        "idx"   => session.local_index,
        "party" => AnilLanRework::Serializer.serialize_party($player.party)
      )
      session.phase = session.remote_index ? :confirm : :await_remote_pick
    end

    def confirm_trade
      session = @session
      peer = peer_for(session)
      return clear_session(_INTL("Parceiro de troca invalido.")) unless session && peer
      their_party = AnilLanRework::Serializer.deserialize_party(peer.party_blob)
      my_pkmn = $player.party[session.local_index]
      their_pkmn = their_party[session.remote_index.to_i]
      return clear_session(_INTL("Nao foi possivel validar a troca.")) unless my_pkmn && their_pkmn

      if pbConfirmMessage(AnilLanRework.ui_format("Enviar {1} por {2}?", my_pkmn.name, their_pkmn.name))
        session.local_confirmed = true
        AnilLanRework.connection.send_packet("trade_confirm",
          "to_id"   => session.peer_id,
          "status"  => "accepted",
          "idx"     => session.local_index
        )
        session.phase = session.remote_confirmed ? :execute : :await_remote_confirm
      else
        AnilLanRework.connection.send_packet("trade_confirm",
          "to_id"  => session.peer_id,
          "status" => "canceled"
        )
        clear_session
      end
    end

    def execute_trade
      session = @session
      peer = peer_for(session)
      return clear_session(_INTL("Parceiro de troca invalido.")) unless session && peer
      their_party = AnilLanRework::Serializer.deserialize_party(peer.party_blob)
      my_idx = session.local_index.to_i
      their_idx = session.remote_index.to_i
      my_pkmn = $player.party[my_idx]
      their_pkmn = their_party[their_idx]
      return clear_session(_INTL("Nao foi possivel concluir a troca.")) unless my_pkmn && their_pkmn

      pbFadeOutIn do
        pbStartTrade(my_idx, their_pkmn, their_pkmn.name, peer.name.to_s, 0)
      end
      $player.party[my_idx] = their_pkmn
      send_party_sync
      if defined?(Game) && Game.respond_to?(:save)
        Game.save
        AnilLanRework.log("auto-save after trade")
      elsif defined?(SaveData) && SaveData.respond_to?(:save_to_file)
        SaveData.save_to_file(SaveData::FILE_PATH)
        AnilLanRework.log("auto-save after trade (SaveData)")
      end
      clear_session
    end
  end
end

module AnilLanRework
  module ItemSync
    @pending_offer_results  = {}
    @pending_incoming_gifts = {}
    @pending_messages       = []

    class << self
      attr_accessor :pending_offer_results
      attr_accessor :pending_incoming_gifts
      attr_accessor :pending_messages
    end

    module_function

    def ensure_scene_ready?
      $scene.is_a?(Scene_Map) && !($game_temp&.message_window_showing) && !(pbMapInterpreterRunning? rescue false)
    end

    def peer_available?(peer)
      return false unless peer.is_a?(AnilLanRework::RemotePeer)
      return false unless AnilLanRework.connected?
      return false if peer.internal_id.to_s.empty?
      peer.map_id.to_i == $game_map.map_id.to_i
    rescue
      false
    end

    def peer_display_name(peer)
      return "" unless peer
      name = peer.name.to_s
      return name unless name.empty?
      peer.internal_id.to_s
    rescue
      ""
    end

    def build_gift_id
      "#{AnilLanRework.self_internal_id}-#{Graphics.frame_count}-#{rand(1_000_000)}"
    end

    def open_bag_for_peer(peer)
      if !peer_available?(peer)
        pbMessage(_INTL("O parceiro nao esta disponivel para receber itens agora.")) rescue nil
        return
      end
      pbFadeOutIn do
        scene = PokemonBag_Scene.new
        screen = PokemonBagScreen.new(scene, $bag, peer)
        screen.pbStartScreen
      end
    rescue => e
      AnilLanRework.log("open_bag_for_peer error #{e.class}: #{e.message}")
      pbMessage(_INTL("Nao foi possivel abrir a Mochila para envio.")) rescue nil
    end

    def send_item(peer, item, quantity)
      return [false, _INTL("O parceiro nao esta disponivel para receber itens agora.")] if !peer_available?(peer)
      item_data = GameData::Item.try_get(item)
      return [false, _INTL("Item invalido.")] if !item_data
      qty = quantity.to_i
      return [false, _INTL("Quantidade invalida.")] if qty <= 0
      return [false, _INTL("Nao ha itens suficientes na Mochila.")] if !$bag.can_remove?(item_data.id, qty)

      gift_id = build_gift_id
      AnilLanRework.connection.send_packet("coop_item_offer",
        "to_id"    => peer.internal_id,
        "gift_id"  => gift_id,
        "item"     => item_data.id.to_s,
        "quantity" => qty
      )

      result = wait_for_offer_result(gift_id)
      return [false, _INTL("O envio falhou por tempo limite.")] if !result

      case result["status"].to_s
      when "accepted"
        if !$bag.remove_all(item_data.id, qty)
          AnilLanRework.connection.send_packet("coop_item_cancel",
            "to_id"   => peer.internal_id,
            "gift_id" => gift_id,
            "reason"  => "missing_item"
          )
          return [false, _INTL("Os itens nao estavam mais disponiveis na Mochila.")]
        end
        AnilLanRework.connection.send_packet("coop_item_commit",
          "to_id"    => peer.internal_id,
          "gift_id"  => gift_id,
          "item"     => item_data.id.to_s,
          "quantity" => qty
        )
        item_name = (qty > 1) ? item_data.portion_name_plural : item_data.portion_name
        return [true, AnilLanRework.ui_format("Enviou {1} {2} para {3}.", qty, item_name, peer_display_name(peer))]
      when "bag_full"
        return [false, AnilLanRework.ui_format("{1} nao tem espaco suficiente na Mochila.", peer_display_name(peer))]
      when "invalid_item"
        return [false, _INTL("O outro jogador nao conseguiu validar esse item.")]
      when "unavailable"
        return [false, _INTL("O parceiro nao esta disponivel para receber itens agora.")]
      else
        return [false, result["message"].to_s.empty? ? _INTL("Nao foi possivel enviar o item.") : result["message"].to_s]
      end
    rescue => e
      AnilLanRework.log("send_item error #{e.class}: #{e.message}")
      [false, _INTL("Erro ao enviar item.")]
    end

    def wait_for_offer_result(gift_id)
      started = Time.now.to_f
      loop do
        packet = @pending_offer_results.delete(gift_id.to_s)
        return packet if packet
        return nil unless AnilLanRework.connected?
        return nil if Time.now.to_f - started >= AnilLanRework::TURN_TIMEOUT
        AnilLanRework::Router.tick
        Graphics.update rescue nil
        Input.update rescue nil
      end
    end

    def on_packet(packet)
      case packet["type"]
      when "coop_item_offer"
        receive_offer(packet)
      when "coop_item_offer_result"
        receive_offer_result(packet)
      when "coop_item_commit"
        receive_commit(packet)
      when "coop_item_cancel"
        receive_cancel(packet)
      end
    end

    def receive_offer(packet)
      sender_id = packet["sender_id"].to_s
      gift_id   = packet["gift_id"].to_s
      item_data = GameData::Item.try_get(packet["item"])
      qty       = packet["quantity"].to_i

      status = if gift_id.empty? || !item_data || qty <= 0
        "invalid_item"
      elsif !$bag.can_add?(item_data.id, qty)
        "bag_full"
      else
        @pending_incoming_gifts[gift_id] = {
          "sender_id" => sender_id,
          "item"      => item_data.id.to_s,
          "quantity"  => qty
        }
        "accepted"
      end

      AnilLanRework.connection.send_packet("coop_item_offer_result",
        "to_id"   => sender_id,
        "gift_id" => gift_id,
        "status"  => status
      )
    rescue => e
      AnilLanRework.log("receive_offer error #{e.class}: #{e.message}")
      if sender_id && !sender_id.empty?
        AnilLanRework.connection.send_packet("coop_item_offer_result",
          "to_id"   => sender_id,
          "gift_id" => gift_id.to_s,
          "status"  => "invalid_item"
        ) rescue nil
      end
    end

    def receive_offer_result(packet)
      gift_id = packet["gift_id"].to_s
      return if gift_id.empty?
      @pending_offer_results[gift_id] = packet
    end

    def receive_commit(packet)
      gift_id = packet["gift_id"].to_s
      cached  = @pending_incoming_gifts.delete(gift_id) || {}
      sender_id = (cached["sender_id"] || packet["sender_id"]).to_s
      item_data = GameData::Item.try_get(cached["item"] || packet["item"])
      qty       = (cached["quantity"] || packet["quantity"]).to_i
      return unless item_data && qty > 0

      if $bag.add(item_data.id, qty)
        peer = AnilLanRework.players[sender_id]
        sender_name = peer_display_name(peer)
        sender_name = sender_id if sender_name.empty?
        item_name = (qty > 1) ? item_data.portion_name_plural : item_data.portion_name
        @pending_messages << AnilLanRework.ui_format("{1} enviou {2} {3} para voce.", sender_name, qty, item_name)
      else
        @pending_messages << _INTL("Nao foi possivel receber o item enviado.")
      end
    rescue => e
      AnilLanRework.log("receive_commit error #{e.class}: #{e.message}")
    end

    def receive_cancel(packet)
      @pending_incoming_gifts.delete(packet["gift_id"].to_s)
    end

    def update_pending
      return unless ensure_scene_ready?
      message = @pending_messages.shift
      pbMessage(message) if message && !message.to_s.empty?
    rescue => e
      AnilLanRework.log("item_sync update_pending error #{e.class}: #{e.message}")
    end
  end
end

class PokemonGlobalMetadata
  attr_accessor :online_market_pokemon
  attr_accessor :online_market_items
  attr_accessor :online_market_payouts
  attr_accessor :online_market_next_listing_id

  alias anil_market_initialize initialize unless method_defined?(:anil_market_initialize)
  def initialize
    anil_market_initialize
    @online_market_pokemon ||= []
    @online_market_items ||= []
    @online_market_payouts ||= {}
    @online_market_next_listing_id ||= 1
  end
end

module AnilLanRework
  module PlayerMarket
    @pending_results  = {}
    @pending_messages = []

    class << self
      attr_accessor :pending_results
      attr_accessor :pending_messages
    end

    module_function

    def ensure_market_metadata
      return unless defined?($PokemonGlobal) && $PokemonGlobal
      $PokemonGlobal.online_market_pokemon ||= []
      $PokemonGlobal.online_market_items ||= []
      $PokemonGlobal.online_market_payouts ||= {}
      $PokemonGlobal.online_market_next_listing_id ||= 1
    end

    def market_ready?
      AnilLanRework.enabled? && AnilLanRework.connected?
    end

    def host_market_id
      return AnilLanRework.self_internal_id if AnilLanRework.host?
      AnilLanRework.connection&.host_id.to_s
    rescue
      ""
    end

    def build_request_id
      "market-#{AnilLanRework.self_internal_id}-#{Graphics.frame_count}-#{rand(1_000_000)}"
    end

    def next_listing_id
      ensure_market_metadata
      listing_id = $PokemonGlobal.online_market_next_listing_id.to_i
      listing_id = 1 if listing_id <= 0
      $PokemonGlobal.online_market_next_listing_id = listing_id + 1
      listing_id
    end

    def host_pokemon_listings
      ensure_market_metadata
      $PokemonGlobal.online_market_pokemon
    end

    def host_item_listings
      ensure_market_metadata
      $PokemonGlobal.online_market_items
    end

    def save_game
      if defined?(Game) && Game.respond_to?(:save)
        Game.save
      elsif defined?(SaveData) && SaveData.respond_to?(:save_to_file)
        SaveData.save_to_file(SaveData::FILE_PATH)
      end
    rescue => e
      AnilLanRework.log("player market save error #{e.class}: #{e.message}")
    end

    def pending_payout_amount_for(seller_id)
      ensure_market_metadata
      key = seller_id.to_s
      return 0 if key.empty?
      $PokemonGlobal.online_market_payouts[key].to_i
    rescue
      0
    end

    def host_pull_payout_for(seller_id)
      ensure_market_metadata
      key = seller_id.to_s
      return 0 if key.empty?
      amount = $PokemonGlobal.online_market_payouts[key].to_i
      return 0 if amount <= 0
      $PokemonGlobal.online_market_payouts.delete(key)
      save_game
      amount
    rescue => e
      AnilLanRework.log("host_pull_payout_for error #{e.class}: #{e.message}")
      0
    end

    def receive_listing_label(listing)
      species_name = pokemon_listing_species_name(listing)
      level = listing.dig("pokemon", "level").to_i
      AnilLanRework.ui_format("{1} Nv.{2}", species_name, level)
    end

    def item_listing_label(listing)
      item_data = GameData::Item.try_get(listing["item"])
      item_name = item_data ? item_data.name.to_s : listing["item"].to_s
      qty = listing["quantity"].to_i
      return item_name if qty <= 1
      AnilLanRework.ui_format("{1} x{2}", item_name, qty)
    end

    def listing_pokemon(listing)
      @listing_pokemon_cache ||= {}
      cache_key = listing["listing_id"] || listing.object_id
      return @listing_pokemon_cache[cache_key] if @listing_pokemon_cache.key?(cache_key)
      @listing_pokemon_cache[cache_key] = AnilLanRework::Serializer.deserialize_pokemon(listing["pokemon"])
    rescue
      nil
    end

    def pokemon_listing_species_name(listing)
      pkmn = listing_pokemon(listing)
      return pkmn.speciesName.to_s if pkmn
      blob = listing["pokemon"]
      species = blob && blob["species"]
      return GameData::Species.get(species).name.to_s if species
      _INTL("Pokemon")
    rescue
      _INTL("Pokemon")
    end

    def pokemon_listing_display_name(listing)
      pkmn = listing_pokemon(listing)
      species_name = pokemon_listing_species_name(listing)
      level = pkmn ? pkmn.level.to_i : listing.dig("pokemon", "level").to_i
      return species_name if level <= 0
      AnilLanRework.ui_format("{1} Nv.{2}", species_name, level)
    end

    def pokemon_listing_purchase_name(listing)
      pkmn = listing_pokemon(listing)
      return pkmn.name.to_s if pkmn && !pkmn.name.to_s.empty?
      pokemon_listing_species_name(listing)
    end

    def pokemon_listing_description(listing)
      pkmn = listing_pokemon(listing)
      return _INTL("Nao foi possivel carregar os dados deste Pokemon.") unless pkmn
      species_name = pkmn.speciesName.to_s
      title = (pkmn.name.to_s.empty? || pkmn.name.to_s == species_name) ? species_name : _INTL("{1} ({2})", pkmn.name, species_name)
      nature_name = pkmn.nature ? pkmn.nature.name.to_s : _INTL("Desconhecida")
      ability_name = pkmn.ability ? pkmn.ability.name.to_s : _INTL("Desconhecida")
      item_name = pkmn.item ? pkmn.item.name.to_s : _INTL("Nenhum")
      AnilLanRework.ui_format("{1}\nNv.{2} / {3}\nHab.: {4}\nObjeto: {5}",
        title, pkmn.level.to_i, nature_name, ability_name, item_name
      )
    rescue
      _INTL("Nao foi possivel carregar os dados deste Pokemon.")
    end

    def item_listing_data(listing)
      GameData::Item.try_get(listing["item"])
    rescue
      nil
    end

    def item_listing_id(listing)
      item_data = item_listing_data(listing)
      item_data ? item_data.id : nil
    end

    def choose_price(message, max_value = 999_999)
      params = ChooseNumberParams.new
      params.setRange(1, max_value)
      params.setDefaultValue([1_000, max_value].min)
      pbMessageChooseNumber(message, params)
    rescue
      0
    end

    def wait_for_result(request_id)
      started = Time.now.to_f
      loop do
        packet = @pending_results.delete(request_id.to_s)
        return packet if packet
        return nil unless AnilLanRework.connected?
        return nil if Time.now.to_f - started >= AnilLanRework::TURN_TIMEOUT
        AnilLanRework::Router.tick
        Graphics.update rescue nil
        Input.update rescue nil
      end
    end

    def queue_result(packet)
      request_id = packet["request_id"].to_s
      return if request_id.empty?
      @pending_results[request_id] = packet
    end

    def fetch_listings(kind)
      kind = kind.to_s
      if AnilLanRework.host?
        return Marshal.load(Marshal.dump(kind == "pokemon" ? host_pokemon_listings : host_item_listings))
      end
      request_id = build_request_id
      host_id = host_market_id
      return [] if host_id.empty?
      AnilLanRework.connection.send_packet("market_request_listings",
        "to_id"       => host_id,
        "request_id"  => request_id,
        "market_kind" => kind
      )
      result = wait_for_result(request_id)
      return [] unless result.is_a?(Hash)
      Array(result["listings"])
    rescue => e
      AnilLanRework.log("fetch_listings error #{e.class}: #{e.message}")
      []
    end

    def can_receive_pokemon?
      return false unless defined?($PokemonStorage) && $PokemonStorage
      return true if $PokemonStorage.respond_to?(:pbFindBoxWithSpace) && $PokemonStorage.pbFindBoxWithSpace >= 0
      return true if $PokemonStorage.respond_to?(:maxBoxes) && $PokemonStorage.respond_to?(:pbFirstFreePos) &&
                     (0...$PokemonStorage.maxBoxes).any? { |box| $PokemonStorage.pbFirstFreePos(box) >= 0 }
      false
    rescue
      false
    end

    def store_pokemon_locally(blob)
      return [false, _INTL("Nao ha espaco livre no PC.")] unless can_receive_pokemon?
      pkmn = AnilLanRework::Serializer.deserialize_pokemon(blob)
      return [false, _INTL("Nao foi possivel restaurar o Pokemon comprado.")] unless pkmn
      box = $PokemonStorage.pbStoreCaught(pkmn)
      return [false, _INTL("Nao ha espaco livre no PC.")] if box.nil? || box.to_i < 0
      [true, AnilLanRework.ui_format("{1} foi enviado para a Caixa {2}.", pkmn.name, box.to_i + 1)]
    rescue => e
      AnilLanRework.log("store_pokemon_locally error #{e.class}: #{e.message}")
      [false, _INTL("Falha ao guardar o Pokemon comprado.")]
    end

    def publish_pokemon(blob, price)
      return [false, _INTL("Mercado indisponivel.")] unless market_ready?
      request_id = build_request_id
      listing = {
        "seller_id"   => AnilLanRework.self_internal_id,
        "seller_name" => AnilLanRework.self_name,
        "price"       => price.to_i,
        "pokemon"     => blob
      }
      if AnilLanRework.host?
        result = host_publish_pokemon(listing)
        return [result["ok"] == true, result["message"].to_s]
      end
      host_id = host_market_id
      return [false, _INTL("Host do mercado indisponivel.")] if host_id.empty?
      AnilLanRework.connection.send_packet("market_publish_pokemon",
        "to_id"      => host_id,
        "request_id" => request_id,
        "listing"    => listing
      )
      result = wait_for_result(request_id)
      return [false, _INTL("Tempo limite ao publicar Pokemon.")] unless result
      [result["ok"] == true, result["message"].to_s]
    end

    def publish_item(item, quantity, price)
      return [false, _INTL("Mercado indisponivel.")] unless market_ready?
      item_data = GameData::Item.try_get(item)
      qty = quantity.to_i
      return [false, _INTL("Item invalido.")] unless item_data
      return [false, _INTL("Quantidade invalida.")] if qty <= 0
      request_id = build_request_id
      listing = {
        "seller_id"   => AnilLanRework.self_internal_id,
        "seller_name" => AnilLanRework.self_name,
        "item"        => item_data.id.to_s,
        "quantity"    => qty,
        "price"       => price.to_i
      }
      if AnilLanRework.host?
        result = host_publish_item(listing)
        return [result["ok"] == true, result["message"].to_s]
      end
      host_id = host_market_id
      return [false, _INTL("Host do mercado indisponivel.")] if host_id.empty?
      AnilLanRework.connection.send_packet("market_publish_item",
        "to_id"      => host_id,
        "request_id" => request_id,
        "listing"    => listing
      )
      result = wait_for_result(request_id)
      return [false, _INTL("Tempo limite ao publicar item.")] unless result
      [result["ok"] == true, result["message"].to_s]
    end

    def purchase_pokemon_listing(listing)
      return [false, _INTL("Nao ha espaco livre no PC.")] unless can_receive_pokemon?
      price = listing["price"].to_i
      return [false, _INTL("Dinheiro insuficiente.")] if $player.money.to_i < price
      request_id = build_request_id
      if AnilLanRework.host?
        result = host_purchase_pokemon(listing["listing_id"], AnilLanRework.self_internal_id)
      else
        host_id = host_market_id
        return [false, _INTL("Host do mercado indisponivel.")] if host_id.empty?
        AnilLanRework.connection.send_packet("market_purchase_pokemon",
          "to_id"      => host_id,
          "request_id" => request_id,
          "listing_id" => listing["listing_id"].to_i
        )
        result = wait_for_result(request_id)
      end
      return [false, _INTL("A compra falhou por tempo limite.")] unless result
      return [false, result["message"].to_s] unless result["ok"] == true
      stored, message = store_pokemon_locally(result["pokemon"])
      return [false, message] unless stored
      $player.money -= result["price"].to_i
      save_game
      [true, message]
    rescue => e
      AnilLanRework.log("purchase_pokemon_listing error #{e.class}: #{e.message}")
      [false, _INTL("Falha ao comprar Pokemon.")]
    end

    def purchase_item_listing(listing)
      item_data = GameData::Item.try_get(listing["item"])
      return [false, _INTL("Item invalido.")] unless item_data
      return [false, _INTL("Dinheiro insuficiente.")] if $player.money.to_i < listing["price"].to_i
      return [false, _INTL("Sem espaco na Mochila.")] unless $bag.can_add?(item_data.id, listing["quantity"].to_i)
      request_id = build_request_id
      if AnilLanRework.host?
        result = host_purchase_item(listing["listing_id"], AnilLanRework.self_internal_id)
      else
        host_id = host_market_id
        return [false, _INTL("Host do mercado indisponivel.")] if host_id.empty?
        AnilLanRework.connection.send_packet("market_purchase_item",
          "to_id"      => host_id,
          "request_id" => request_id,
          "listing_id" => listing["listing_id"].to_i
        )
        result = wait_for_result(request_id)
      end
      return [false, _INTL("A compra falhou por tempo limite.")] unless result
      return [false, result["message"].to_s] unless result["ok"] == true
      qty = result["quantity"].to_i
      $bag.add(item_data.id, qty)
      $player.money -= result["price"].to_i
      save_game
      item_name = qty > 1 ? item_data.portion_name_plural : item_data.portion_name
      [true, AnilLanRework.ui_format("Comprou {1} {2}.", qty, item_name)]
    rescue => e
      AnilLanRework.log("purchase_item_listing error #{e.class}: #{e.message}")
      [false, _INTL("Falha ao comprar item.")]
    end

    def host_publish_pokemon(listing)
      ensure_market_metadata
      price = listing["price"].to_i
      return { "ok" => false, "message" => _INTL("Preco invalido.") } if price <= 0
      blob = listing["pokemon"]
      return { "ok" => false, "message" => _INTL("Pokemon invalido.") } unless blob.is_a?(Hash)
      host_pokemon_listings << listing.merge("listing_id" => next_listing_id, "created_at" => Time.now.to_i)
      save_game
      { "ok" => true, "message" => _INTL("Pokemon colocado a venda no mercado online.") }
    end

    def host_publish_item(listing)
      ensure_market_metadata
      item_data = GameData::Item.try_get(listing["item"])
      qty = listing["quantity"].to_i
      price = listing["price"].to_i
      return { "ok" => false, "message" => _INTL("Item invalido.") } unless item_data
      return { "ok" => false, "message" => _INTL("Quantidade invalida.") } if qty <= 0
      return { "ok" => false, "message" => _INTL("Preco invalido.") } if price <= 0
      host_item_listings << listing.merge("listing_id" => next_listing_id, "created_at" => Time.now.to_i)
      save_game
      { "ok" => true, "message" => _INTL("Item colocado a venda no mercado online.") }
    end

    def credit_sale_to_seller(seller_id, amount)
      ensure_market_metadata
      seller_key = seller_id.to_s
      return if seller_key.empty? || amount.to_i <= 0
      if seller_key == AnilLanRework.self_internal_id
        $player.money += amount.to_i
        @pending_messages << AnilLanRework.ui_format("Recebeu ${1} por uma venda online.", amount.to_i)
      else
        current = $PokemonGlobal.online_market_payouts[seller_key].to_i
        $PokemonGlobal.online_market_payouts[seller_key] = current + amount.to_i
      end
      save_game
      flush_pending_payouts_for_online_players
    end

    def host_purchase_pokemon(listing_id, buyer_id)
      ensure_market_metadata
      idx = host_pokemon_listings.index { |entry| entry["listing_id"].to_i == listing_id.to_i }
      return { "ok" => false, "message" => _INTL("Essa oferta nao esta mais disponivel.") } if idx.nil?
      listing = host_pokemon_listings[idx]
      return { "ok" => false, "message" => _INTL("Nao podes comprar o teu proprio Pokemon.") } if listing["seller_id"].to_s == buyer_id.to_s
      host_pokemon_listings.delete_at(idx)
      credit_sale_to_seller(listing["seller_id"], listing["price"].to_i)
      save_game
      {
        "ok"      => true,
        "message" => _INTL("Compra concluida."),
        "price"   => listing["price"].to_i,
        "pokemon" => listing["pokemon"]
      }
    end

    def host_purchase_item(listing_id, buyer_id)
      ensure_market_metadata
      idx = host_item_listings.index { |entry| entry["listing_id"].to_i == listing_id.to_i }
      return { "ok" => false, "message" => _INTL("Essa oferta nao esta mais disponivel.") } if idx.nil?
      listing = host_item_listings[idx]
      return { "ok" => false, "message" => _INTL("Nao podes comprar o teu proprio item.") } if listing["seller_id"].to_s == buyer_id.to_s
      host_item_listings.delete_at(idx)
      credit_sale_to_seller(listing["seller_id"], listing["price"].to_i)
      save_game
      {
        "ok"       => true,
        "message"  => _INTL("Compra concluida."),
        "price"    => listing["price"].to_i,
        "item"     => listing["item"],
        "quantity" => listing["quantity"].to_i
      }
    end

    def flush_pending_payouts_for_online_players
      return unless AnilLanRework.host?
      ensure_market_metadata
      payouts = $PokemonGlobal.online_market_payouts
      payouts.keys.each do |seller_id|
        next if seller_id.to_s.empty?
        amount = payouts[seller_id].to_i
        next if amount <= 0
        if seller_id.to_s == AnilLanRework.self_internal_id
          $player.money += amount
          @pending_messages << AnilLanRework.ui_format("Recebeu ${1} por vendas online pendentes.", amount)
          payouts.delete(seller_id)
          next
        end
        next unless AnilLanRework.players[seller_id.to_s]
        AnilLanRework.connection.send_packet("market_payout",
          "to_id"  => seller_id.to_s,
          "amount" => amount
        )
        payouts.delete(seller_id)
      end
      save_game
    rescue => e
      AnilLanRework.log("flush_pending_payouts_for_online_players error #{e.class}: #{e.message}")
    end

    def receive_payout(packet)
      amount = packet["amount"].to_i
      return if amount <= 0
      $player.money += amount
      @pending_messages << AnilLanRework.ui_format("Recebeste ${1} por vendas online.", amount)
      save_game
    end

    class OnlineItemMarketAdapter
      def getMoneyString
        pbGetGoldString
      end

      def getDisplayName(listing)
        AnilLanRework::PlayerMarket.item_listing_label(listing)
      end

      def getDisplayNamePlural(listing)
        getDisplayName(listing)
      end

      def getDisplayPrice(listing, _selling = false)
        _INTL("$ {1}", listing["price"].to_i.to_s_formatted)
      end

      def getDescription(listing)
        item_data = AnilLanRework::PlayerMarket.item_listing_data(listing)
        return item_data.description if item_data
        _INTL("Nao foi possivel carregar a descricao deste item.")
      end

      def getQuantity(listing)
        item_id = AnilLanRework::PlayerMarket.item_listing_id(listing)
        return 0 if !item_id
        $bag.quantity(item_id)
      end

      def icon_item(listing)
        AnilLanRework::PlayerMarket.item_listing_id(listing)
      end
    end

    class OnlinePokemonMarketAdapter
      def getMoneyString
        pbGetGoldString
      end

      def getDisplayName(listing)
        AnilLanRework::PlayerMarket.pokemon_listing_display_name(listing)
      end

      def getDisplayNamePlural(listing)
        getDisplayName(listing)
      end

      def getDisplayPrice(listing, _selling = false)
        _INTL("$ {1}", listing["price"].to_i.to_s_formatted)
      end

      def getDescription(listing)
        AnilLanRework::PlayerMarket.pokemon_listing_description(listing)
      end
    end

    class OnlineItemMarketScene < PokemonMart_Scene
      def pbRefresh
        itemwindow = @sprites["itemwindow"]
        listing = itemwindow.item
        @sprites["icon"].item = @adapter.icon_item(listing)
        @sprites["itemtextwindow"].text =
          (listing) ? @adapter.getDescription(listing) : _INTL("Cancelar a compra.")
        @sprites["qtywindow"].visible = !listing.nil?
        @sprites["qtywindow"].text    = _INTL("Na Mochila:<r>{1}", @adapter.getQuantity(listing))
        @sprites["qtywindow"].y       = Graphics.height - 102 - @sprites["qtywindow"].height
        @sprites["qtywindow"].baseColor   = Color.new(250, 250, 250)
        @sprites["qtywindow"].shadowColor = Color.new(75, 75, 75)
        itemwindow.refresh
        @sprites["moneywindow"].text = _INTL("Dinheiro:\n<r>{1}", @adapter.getMoneyString)
        @sprites["moneywindow"].baseColor   = Color.new(250, 250, 250)
        @sprites["moneywindow"].shadowColor = Color.new(75, 75, 75)
      end

      def pbStartBuyScene(stock, adapter)
        pbScrollMap(6, 5, 5)
        @viewport = Viewport.new(0, 0, Graphics.width, Graphics.height)
        @viewport.z = 99999
        @stock = stock
        @adapter = adapter
        @sprites = {}
        @sprites["background"] = IconSprite.new(0, 0, @viewport)
        @sprites["background"].setBitmap("Graphics/UI/Mart/bg")
        @sprites["icon"] = ItemIconSprite.new(36, Graphics.height - 50, nil, @viewport)
        winAdapter = BuyAdapter.new(adapter)
        @sprites["itemwindow"] = Window_PokemonMart.new(
          stock, winAdapter, Graphics.width - 316 - 16, 10, 330 + 16, Graphics.height - 124
        )
        @sprites["itemwindow"].viewport = @viewport
        @sprites["itemwindow"].index = 0
        @sprites["itemwindow"].refresh
        @sprites["itemtextwindow"] = Window_UnformattedTextPokemon.newWithSize(
          "", 64, Graphics.height - 96 - 16, Graphics.width - 64, 128, @viewport
        )
        pbPrepareWindow(@sprites["itemtextwindow"])
        @sprites["itemtextwindow"].baseColor = Color.new(248, 248, 248)
        @sprites["itemtextwindow"].shadowColor = Color.black
        @sprites["itemtextwindow"].windowskin = nil
        @sprites["helpwindow"] = Window_AdvancedTextPokemon.new("")
        pbPrepareWindow(@sprites["helpwindow"])
        @sprites["helpwindow"].visible = false
        @sprites["helpwindow"].viewport = @viewport
        pbBottomLeftLines(@sprites["helpwindow"], 1)
        @sprites["moneywindow"] = Window_AdvancedTextPokemon.new("")
        pbPrepareWindow(@sprites["moneywindow"])
        @sprites["moneywindow"].setSkin("Graphics/Windowskins/goldskin")
        @sprites["moneywindow"].visible = true
        @sprites["moneywindow"].viewport = @viewport
        @sprites["moneywindow"].x = 0
        @sprites["moneywindow"].y = 0
        @sprites["moneywindow"].width = 190
        @sprites["moneywindow"].height = 96
        @sprites["moneywindow"].baseColor = Color.new(88, 88, 80)
        @sprites["moneywindow"].shadowColor = Color.new(168, 184, 184)
        @sprites["qtywindow"] = Window_AdvancedTextPokemon.new("")
        pbPrepareWindow(@sprites["qtywindow"])
        @sprites["qtywindow"].setSkin("Graphics/Windowskins/goldskin")
        @sprites["qtywindow"].viewport = @viewport
        @sprites["qtywindow"].width = 190
        @sprites["qtywindow"].height = 64
        @sprites["qtywindow"].baseColor = Color.new(88, 88, 80)
        @sprites["qtywindow"].shadowColor = Color.new(168, 184, 184)
        @sprites["qtywindow"].text = _INTL("Na Mochila:<r>{1}", @adapter.getQuantity(@sprites["itemwindow"].item))
        @sprites["qtywindow"].y = Graphics.height - 102 - @sprites["qtywindow"].height
        pbDeactivateWindows(@sprites)
        @buying = true
        pbRefresh
        Graphics.frame_reset
      end
    end

    class OnlinePokemonMarketScene < PokemonMart_Scene
      def pbRefresh
        itemwindow = @sprites["itemwindow"]
        listing = itemwindow.item
        @sprites["pricewindow"].visible = !listing.nil?
        @sprites["pricewindow"].text = listing ? _INTL("Preco:\n<r>{1}", @adapter.getDisplayPrice(listing)) : ""
        @sprites["pricewindow"].baseColor   = Color.new(250, 250, 250)
        @sprites["pricewindow"].shadowColor = Color.new(75, 75, 75)
        @sprites["itemtextwindow"].text =
          (listing) ? @adapter.getDescription(listing) : _INTL("Cancelar a compra.")
        itemwindow.refresh
        @sprites["moneywindow"].text = _INTL("Dinheiro:\n<r>{1}", @adapter.getMoneyString)
        @sprites["moneywindow"].baseColor   = Color.new(250, 250, 250)
        @sprites["moneywindow"].shadowColor = Color.new(75, 75, 75)
      end

      def pbStartBuyScene(stock, adapter)
        pbScrollMap(6, 5, 5)
        @viewport = Viewport.new(0, 0, Graphics.width, Graphics.height)
        @viewport.z = 99999
        @stock = stock
        @adapter = adapter
        @sprites = {}
        @sprites["background"] = IconSprite.new(0, 0, @viewport)
        @sprites["background"].setBitmap("Graphics/UI/Mart/bg")
        winAdapter = BuyAdapter.new(adapter)
        @sprites["itemwindow"] = Window_PokemonMart.new(
          stock, winAdapter, Graphics.width - 316 - 16, 10, 330 + 16, Graphics.height - 124
        )
        @sprites["itemwindow"].viewport = @viewport
        @sprites["itemwindow"].index = 0
        @sprites["itemwindow"].refresh
        @sprites["itemtextwindow"] = Window_UnformattedTextPokemon.newWithSize(
          "", 64, Graphics.height - 96 - 16, Graphics.width - 64, 128, @viewport
        )
        pbPrepareWindow(@sprites["itemtextwindow"])
        @sprites["itemtextwindow"].baseColor = Color.new(248, 248, 248)
        @sprites["itemtextwindow"].shadowColor = Color.black
        @sprites["itemtextwindow"].windowskin = nil
        @sprites["helpwindow"] = Window_AdvancedTextPokemon.new("")
        pbPrepareWindow(@sprites["helpwindow"])
        @sprites["helpwindow"].visible = false
        @sprites["helpwindow"].viewport = @viewport
        pbBottomLeftLines(@sprites["helpwindow"], 1)
        @sprites["moneywindow"] = Window_AdvancedTextPokemon.new("")
        pbPrepareWindow(@sprites["moneywindow"])
        @sprites["moneywindow"].setSkin("Graphics/Windowskins/goldskin")
        @sprites["moneywindow"].visible = true
        @sprites["moneywindow"].viewport = @viewport
        @sprites["moneywindow"].x = 0
        @sprites["moneywindow"].y = 0
        @sprites["moneywindow"].width = 190
        @sprites["moneywindow"].height = 96
        @sprites["moneywindow"].baseColor = Color.new(88, 88, 80)
        @sprites["moneywindow"].shadowColor = Color.new(168, 184, 184)
        @sprites["pricewindow"] = Window_AdvancedTextPokemon.new("")
        pbPrepareWindow(@sprites["pricewindow"])
        @sprites["pricewindow"].setSkin("Graphics/Windowskins/goldskin")
        @sprites["pricewindow"].viewport = @viewport
        @sprites["pricewindow"].visible = false
        @sprites["pricewindow"].x = 0
        @sprites["pricewindow"].y = Graphics.height - 154
        @sprites["pricewindow"].width = 190
        @sprites["pricewindow"].height = 96
        @sprites["pricewindow"].baseColor = Color.new(88, 88, 80)
        @sprites["pricewindow"].shadowColor = Color.new(168, 184, 184)
        pbDeactivateWindows(@sprites)
        @buying = true
        pbRefresh
        Graphics.frame_reset
      end

      def pbEndScene
        pbEndBuyScene
      end
    end

    class OnlineItemMarketScreen
      def initialize(scene, listings)
        @scene = scene
        @stock = listings
        @adapter = OnlineItemMarketAdapter.new
      end

      def pbBuyScreen
        @scene.pbStartBuyScene(@stock, @adapter)
        loop do
          listing = @scene.pbChooseBuyItem
          break if !listing
          price = listing["price"].to_i
          if $player.money.to_i < price
            @scene.pbDisplayPaused(_INTL("Dinheiro insuficiente."))
            next
          end
          item_name = item_listing_label(listing)
          next if !@scene.pbConfirm(_INTL("Comprar {1} por ${2}?", item_name, price.to_s_formatted))
          ok, message = AnilLanRework::PlayerMarket.purchase_item_listing(listing)
          if ok
            @scene.pbDisplayPaused(message) { pbSEPlay("Mart buy item") }
            break
          end
          @scene.pbDisplayPaused(message)
          break if message.to_s =~ /nao esta mais disponivel/i
        end
        @scene.pbEndBuyScene
      end

      private

      def item_listing_label(listing)
        AnilLanRework::PlayerMarket.item_listing_label(listing)
      end
    end

    class OnlinePokemonMarketScreen
      def initialize(scene, listings)
        @scene = scene
        @stock = listings
        @adapter = OnlinePokemonMarketAdapter.new
      end

      def pbBuyScreen
        @scene.pbStartBuyScene(@stock, @adapter)
        loop do
          listing = @scene.pbChooseBuyItem
          break if !listing
          price = listing["price"].to_i
          if $player.money.to_i < price
            @scene.pbDisplayPaused(_INTL("Dinheiro insuficiente."))
            next
          end
          pokemon_name = AnilLanRework::PlayerMarket.pokemon_listing_purchase_name(listing)
          next if !@scene.pbConfirm(_INTL("Comprar {1} por ${2}?", pokemon_name, price.to_s_formatted))
          ok, message = AnilLanRework::PlayerMarket.purchase_pokemon_listing(listing)
          if ok
            @scene.pbDisplayPaused(message) { pbSEPlay("Mart buy item") }
            break
          end
          @scene.pbDisplayPaused(message)
          break if message.to_s =~ /nao esta mais disponivel/i
        end
        @scene.pbEndScene
      end
    end

    class OnlinePokemonStorage
      attr_reader :boxes
      attr_accessor :currentBox

      def initialize(listings)
        @boxes = [PokemonBox.new(_INTL("Loja de Jogadores"), PokemonBox::BOX_SIZE)]
        @party = []
        @currentBox = 0
        replace_listings(listings)
      end

      def replace_listings(listings)
        @listings = Array(listings)
        @boxes[0] = PokemonBox.new(_INTL("Loja de Jogadores"), PokemonBox::BOX_SIZE)
        @boxes[0].background = 0
        @listings.first(PokemonBox::BOX_SIZE).each_with_index do |listing, i|
          @boxes[0][i] = AnilLanRework::PlayerMarket.listing_pokemon(listing)
        end
      end

      def party
        @party
      end

      def maxBoxes
        @boxes.length
      end

      def [](x, y = nil)
        return (x == -1) ? @party : @boxes[x] if y.nil?
        return (x == -1) ? @party[y] : @boxes[x][y]
      end

      def market_listing_at(box, index)
        return nil if box.to_i != 0
        @listings[index]
      end

      def listing_count
        @listings.length
      end

      def empty?
        @listings.empty?
      end

      def isAvailableWallpaper?(_wallpaper)
        true
      end
    end

    class OnlinePokemonStorageScene < PokemonStorageScene
      def pbUpdateOverlay(selection, party = nil)
        overlay = @sprites["overlay"].bitmap
        overlay.clear
        buttonbase = Color.new(248, 248, 248)
        buttonshadow = Color.new(80, 80, 80)
        pbDrawTextPositions(
          overlay,
          [[_INTL("Ofertas: {1}", (@storage.listing_count rescue 0)), 270, 334, :center, buttonbase, buttonshadow, :outline],
           [_INTL("Sair"), 446, 334, :center, buttonbase, buttonshadow, :outline]]
        )
        pokemon = nil
        if @screen.pbHeldPokemon
          pokemon = @screen.pbHeldPokemon
        elsif selection >= 0
          pokemon = (party) ? party[selection] : @storage[@storage.currentBox, selection]
        end
        if !pokemon
          @sprites["pokemon"].visible = false
          return
        end
        @sprites["pokemon"].visible = true
        base   = Color.new(88, 88, 80)
        shadow = Color.new(168, 184, 184)
        nonbase   = Color.new(208, 208, 208)
        nonshadow = Color.new(224, 224, 224)
        pokename = pokemon.name
        textstrings = [[pokename, 10, 14, :left, base, shadow]]
        if !pokemon.egg?
          imagepos = []
          if pokemon.male?
            textstrings.push([_INTL("♂"), 148, 14, :left, Color.new(24, 112, 216), Color.new(136, 168, 208)])
          elsif pokemon.female?
            textstrings.push([_INTL("♀"), 148, 14, :left, Color.new(248, 56, 32), Color.new(224, 152, 144)])
          end
          imagepos.push([_INTL("Graphics/UI/Storage/overlay_lv"), 6, 246])
          textstrings.push([pokemon.level.to_s, 28, 240, :left, base, shadow])
          if pokemon.ability
            textstrings.push([pokemon.ability.name, 86, 312, :center, base, shadow])
          else
            textstrings.push([_INTL("Sin habilidad"), 86, 312, :center, nonbase, nonshadow])
          end
          listing = @storage.market_listing_at(@storage.currentBox, selection)
          if listing
            textstrings.push([_INTL("$ {1}", listing["price"].to_i.to_s_formatted), 86, 348, :center, base, shadow])
          else
            textstrings.push([_INTL("Sem preco"), 86, 348, :center, nonbase, nonshadow])
          end
          imagepos.push(["Graphics/UI/shiny", 156, 198]) if pokemon.shiny? && !pokemon.super_shiny?
          imagepos.push(["Graphics/UI/shiny_ur", 156, 198]) if pokemon.super_shiny?
          typebitmap = AnimatedBitmap.new(_INTL("Graphics/UI/types"))
          pokemon.types.each_with_index do |type, i|
            type_number = GameData::Type.get(type).icon_position
            type_rect = Rect.new(0, type_number * 28, 64, 28)
            type_x = (pokemon.types.length == 1) ? 52 : 18 + (70 * i)
            overlay.blt(type_x, 272, typebitmap.bitmap, type_rect)
          end
          drawMarkings(overlay, 70, 240, 128, 20, pokemon.markings)
          pbDrawImagePositions(overlay, imagepos)
          typebitmap.dispose
        end
        pbDrawTextPositions(overlay, textstrings)
        @sprites["pokemon"].setPokemonBitmap(pokemon)
        @sprites["pokemon"].make_grey_if_fainted = pokemon.perma_faint
      end
    end

    class OnlinePokemonStorageScreen < PokemonStorageScreen
      def initialize(scene, storage, refresh_proc)
        super(scene, storage)
        @refresh_proc = refresh_proc
      end

      def pbStartBuyScreen
        $game_temp.in_storage = true
        @heldpkmn = nil
        @scene.pbStartBox(self, 1)
        loop do
          selected = @scene.pbSelectBox(@storage.party)
          break if selected.nil?
          case selected[0]
          when -3
            break if pbConfirm(_INTL("Fechar a loja de jogadores?"))
            next
          when -4
            next
          end
          pokemon = @storage[selected[0], selected[1]]
          next if !pokemon
          listing = @storage.market_listing_at(selected[0], selected[1])
          next if !listing
          command = pbShowCommands(_INTL("Selecionaste {1}.", pokemon.name),
                                   [_INTL("Comprar"), _INTL("Resumo"), _INTL("Cancelar")])
          case command
          when 0
            price = listing["price"].to_i
            if $player.money.to_i < price
              pbDisplay(_INTL("Dinheiro insuficiente."))
              next
            end
            next if !pbConfirm(_INTL("Comprar {1} por ${2}?", pokemon.name, price.to_s_formatted))
            ok, message = AnilLanRework::PlayerMarket.purchase_pokemon_listing(listing)
            pbDisplay(message)
            refresh_market
            break if ok || @storage.empty?
          when 1
            pbSummary(selected, nil)
          end
        end
        @scene.pbCloseBox
        $game_temp.in_storage = false
      end

      def pbBoxCommands
      end

      private

      def refresh_market
        listings = @refresh_proc.call
        @storage.replace_listings(listings)
        @scene.pbHardRefresh
        pbDisplay(_INTL("Nao ha nada a venda.")) if @storage.empty?
      end
    end

    def on_packet(packet)
      case packet["type"]
      when "market_listings", "market_action_result"
        queue_result(packet)
      when "market_payout"
        receive_payout(packet)
      when "market_request_listings"
        handle_request_listings(packet) if AnilLanRework.host?
      when "market_publish_pokemon"
        handle_publish_pokemon(packet) if AnilLanRework.host?
      when "market_publish_item"
        handle_publish_item(packet) if AnilLanRework.host?
      when "market_purchase_pokemon"
        handle_purchase_pokemon(packet) if AnilLanRework.host?
      when "market_purchase_item"
        handle_purchase_item(packet) if AnilLanRework.host?
      end
    end

    def handle_request_listings(packet)
      kind = packet["market_kind"].to_s
      listings = kind == "pokemon" ? host_pokemon_listings : host_item_listings
      AnilLanRework.connection.send_packet("market_listings",
        "to_id"       => packet["sender_id"].to_s,
        "request_id"  => packet["request_id"].to_s,
        "market_kind" => kind,
        "listings"    => listings
      )
    end

    def handle_publish_pokemon(packet)
      result = host_publish_pokemon(packet["listing"] || {})
      AnilLanRework.connection.send_packet("market_action_result",
        "to_id"      => packet["sender_id"].to_s,
        "request_id" => packet["request_id"].to_s,
        "ok"         => result["ok"] == true,
        "message"    => result["message"].to_s
      )
    end

    def handle_publish_item(packet)
      result = host_publish_item(packet["listing"] || {})
      AnilLanRework.connection.send_packet("market_action_result",
        "to_id"      => packet["sender_id"].to_s,
        "request_id" => packet["request_id"].to_s,
        "ok"         => result["ok"] == true,
        "message"    => result["message"].to_s
      )
    end

    def handle_purchase_pokemon(packet)
      result = host_purchase_pokemon(packet["listing_id"], packet["sender_id"])
      AnilLanRework.connection.send_packet("market_action_result",
        "to_id"      => packet["sender_id"].to_s,
        "request_id" => packet["request_id"].to_s,
        "ok"         => result["ok"] == true,
        "message"    => result["message"].to_s,
        "price"      => result["price"],
        "pokemon"    => result["pokemon"]
      )
    end

    def handle_purchase_item(packet)
      result = host_purchase_item(packet["listing_id"], packet["sender_id"])
      AnilLanRework.connection.send_packet("market_action_result",
        "to_id"      => packet["sender_id"].to_s,
        "request_id" => packet["request_id"].to_s,
        "ok"         => result["ok"] == true,
        "message"    => result["message"].to_s,
        "price"      => result["price"],
        "item"       => result["item"],
        "quantity"   => result["quantity"]
      )
    end

    def update_pending
      message = @pending_messages.shift
      pbMessage(message) if message && !message.to_s.empty?
    rescue => e
      AnilLanRework.log("player market update_pending error #{e.class}: #{e.message}")
    end

    def open_remote_blob_summary(blob)
      pkmn = AnilLanRework::Serializer.deserialize_pokemon(blob)
      return unless pkmn
      pbFadeOutIn do
        scene = PokemonSummary_Scene.new
        screen = PokemonSummaryScreen.new(scene)
        screen.pbStartScreen([pkmn], 0)
      end
    rescue => e
      AnilLanRework.log("open_remote_blob_summary error #{e.class}: #{e.message}")
    end

    def open_pc_buy_menu
      listings = fetch_listings("pokemon")
      if listings.empty?
        pbMessage(_INTL("Nao ha nada a venda."))
        return
      end
      storage = OnlinePokemonStorage.new(listings)
      scene = OnlinePokemonStorageScene.new
      screen = OnlinePokemonStorageScreen.new(scene, storage, proc { fetch_listings("pokemon") })
      screen.pbStartBuyScreen
    end

    def open_item_buy_menu
      listings = fetch_listings("item")
      if listings.empty?
        pbMessage(_INTL("Nao ha nada a venda."))
        return
      end
      scene = OnlineItemMarketScene.new
      screen = OnlineItemMarketScreen.new(scene, listings)
      screen.pbBuyScreen
    end

    def open_item_sell_menu
      return pbMessage(_INTL("Precisas de uma sessao online para usar o mercado.")) unless market_ready?
      scene = PokemonBag_Scene.new
      screen = PokemonBagScreen.new(scene, $bag)
      item = screen.pbChooseItemScreen(proc { |itm| next false if !itm; next false if GameData::Item.get(itm).is_important?; true })
      return if !item
      max_qty = $bag.quantity(item)
      return if max_qty <= 0
      qty = max_qty
      if max_qty > 1
        params = ChooseNumberParams.new
        params.setRange(1, max_qty)
        params.setDefaultValue(1)
        qty = pbMessageChooseNumber(_INTL("Quantidade para vender online?"), params)
      end
      return if qty.to_i <= 0
      price = choose_price(_INTL("Preco do lote para o mercado?"))
      return if price.to_i <= 0
      ok, message = publish_item(item, qty, price)
      if ok
        $bag.remove(item, qty)
        save_game
      end
      pbMessage(message)
    rescue => e
      AnilLanRework.log("open_item_sell_menu error #{e.class}: #{e.message}")
      pbMessage(_INTL("Nao foi possivel publicar o item."))
    end

    def open_peer_follower_summary(peer)
      return unless peer
      party = AnilLanRework::Serializer.deserialize_party(peer.party_blob)
      pkmn = party.first
      if !pkmn
        pbMessage(_INTL("Nao foi possivel obter o Pokemon follower desse jogador."))
        return
      end
      pbFadeOutIn do
        scene = PokemonSummary_Scene.new
        screen = PokemonSummaryScreen.new(scene)
        screen.pbStartScreen([pkmn], 0)
      end
    rescue => e
      AnilLanRework.log("open_peer_follower_summary error #{e.class}: #{e.message}")
      pbMessage(_INTL("Falha ao abrir os dados do Pokemon do outro jogador."))
    end

    def sell_storage_selected(storage_screen, selected, pokemon)
      return false unless storage_screen && selected && pokemon
      return pbMessage(_INTL("Nao podes vender Ovos no mercado online.")) if pokemon.egg?
      if pokemon.hasItem?
        pbMessage(_INTL("Nao podes vender Pokemon segurando objetos. Retira o item primeiro."))
        return false
      end
      if selected[0].to_i == -1
        able_count = $player.party.count { |pkmn| pkmn && !pkmn.egg? && pkmn.hp.to_i > 0 }
        if pokemon.hp.to_i > 0 && able_count <= 1
          pbMessage(_INTL("Nao podes vender o teu ultimo Pokemon capaz de batalhar."))
          return false
        end
      end
      price = choose_price(_INTL("Preco do Pokemon no mercado?"))
      return false if price.to_i <= 0
      ok, message = publish_pokemon(AnilLanRework::Serializer.serialize_pokemon(pokemon), price)
      if ok
        storage_screen.storage.pbDelete(selected[0], selected[1])
        storage_screen.scene.pbHardRefresh rescue storage_screen.scene.pbRefresh rescue nil
        save_game
      end
      pbMessage(message)
      ok
    rescue => e
      AnilLanRework.log("sell_storage_selected error #{e.class}: #{e.message}")
      pbMessage(_INTL("Nao foi possivel vender esse Pokemon agora."))
      false
    end
  end
end

module AnilLanRework
  module Router
    PAYOUT_FLUSH_TICK = 300 unless const_defined?(:PAYOUT_FLUSH_TICK)
    @last_tick_frame = -1
    @last_player_send = -1
    @last_party_send = -1
    @last_snapshot = -1
    @last_event_stream = -1
    @last_payout_flush = -1
    @peer_debug_snapshot = {}

    class << self
      attr_accessor :last_payout_flush
    end
    module_function

    def tick
      return unless AnilLanRework.connected?
      
      # Evitar processamento múltiplo no mesmo frame (correção para spam de pacotes)
      current_frame = Graphics.frame_count
      return if current_frame == @last_tick_frame
      @last_tick_frame = current_frame

      AnilLanRework.connection.tick

      if !AnilLanRework::WorldSync.input_locked? &&
         current_frame - @last_player_send >= AnilLanRework::PLAYER_SEND_TICK
        @last_player_send = current_frame
        AnilLanRework::WorldSync.send_player_state
      end
      if current_frame - @last_party_send >= AnilLanRework::PARTY_SEND_TICK
        @last_party_send = current_frame
        AnilLanRework::TradeSync.send_party_sync
      end
      if AnilLanRework.host? && current_frame - @last_event_stream >= AnilLanRework::EVENT_STREAM_TICK
        @last_event_stream = current_frame
        AnilLanRework::WorldSync.send_event_stream_if_host
      end
      if AnilLanRework.host? && current_frame - @last_snapshot >= AnilLanRework::SNAPSHOT_SEND_TICK
        @last_snapshot = current_frame
        AnilLanRework::WorldSync.send_snapshot_if_host
      end
      if AnilLanRework.host? && current_frame - @last_payout_flush >= PAYOUT_FLUSH_TICK
        @last_payout_flush = current_frame
        AnilLanRework::PlayerMarket.flush_pending_payouts_for_online_players
      end
      AnilLanRework.connection.flush_batch

      AnilLanRework.connection.drain { |packet| route_packet(packet) }
      AnilLanRework::BattleSync.expire_outgoing_invites
      AnilLanRework::WorldSync.apply_pending_snapshot
      AnilLanRework::WorldSync.apply_pending_event_stream
    rescue => e
      AnilLanRework.log("router tick error #{e.class}: #{e.message}")
    end

    def route_packet(packet)
      case packet["type"]
      when "peer_joined", "player_state"
        merge_peer_from_packet(packet)
      when "peer_left"
        peer_id = packet["peer_id"].to_s
        peer = AnilLanRework.players[peer_id]
        if peer
          AnilLanRework.add_popup("#{peer.name} saiu")
          AnilLanRework.players.delete(peer_id)
        end
      when "world_snapshot"
        AnilLanRework::WorldSync.queue_snapshot(packet)
      when "world_event_stream"
        AnilLanRework::WorldSync.queue_event_stream(packet)
      when "battle_request"
        merge_peer_from_packet(packet)
        AnilLanRework::BattleSync.store_coop_request(packet)
      when "battle_response"
        AnilLanRework::BattleSync.store_battle_response(packet)
      when "battle_action"
        AnilLanRework::BattleSync.queue_remote_action(packet)
      when "battle_foe_action"
        AnilLanRework::BattleSync.queue_remote_foe_action(packet)
      when "battle_foe_turn"
        AnilLanRework::BattleSync.queue_remote_foe_turn(packet)
      when "battle_hp_event"
        AnilLanRework::BattleSync.queue_remote_hp_event(packet)
      when "battle_status_event"
        AnilLanRework::BattleSync.queue_remote_status_event(packet)
      when "battle_capture_result"
        AnilLanRework::BattleSync.queue_remote_capture_result(packet)
      when "battle_text_step"
        AnilLanRework::BattleSync.queue_remote_text_step(packet)
      when "battle_text_state"
        AnilLanRework::BattleSync.queue_remote_text_state(packet)
      when "battle_manual_lock"
        AnilLanRework::BattleSync.queue_remote_manual_lock(packet)
      when "battle_phase_sync"
        AnilLanRework::BattleSync.queue_remote_phase_sync(packet)
      when "battle_called_move"
        AnilLanRework::BattleSync.queue_remote_called_move(packet)
      when "battle_turn_hash"
        AnilLanRework::BattleSync.queue_remote_turn_hash(packet)
      when "party_sync"
        merge_peer_from_packet(packet)
        AnilLanRework::TradeSync.on_packet(packet)
      when "party_request"
        AnilLanRework::TradeSync.send_party_sync(packet["sender_id"].to_s)
      when "battle_invite"
        merge_peer_from_packet(packet)
        AnilLanRework::BattleSync.store_incoming_invite(packet)
      when "battle_accept"
        merge_peer_from_packet(packet)
        AnilLanRework::BattleSync.receive_accept(packet)
      when "battle_decline"
        AnilLanRework::BattleSync.receive_decline(packet)
      when "battle_switch"
        AnilLanRework::BattleSync.queue_remote_switch(packet)
      when "battle_forced_switch"
        AnilLanRework::BattleSync.queue_remote_forced_switch(packet)
      when "battle_turn"
        AnilLanRework::BattleSync.queue_remote_turn(packet)
      when "battle_end"
        AnilLanRework::BattleSync.clear_context
      when "remote_poke_battle_request"
        AnilLanRework::WorldSync.handle_remote_poke_battle_request(packet)
      when "trade_invite", "trade_accept", "trade_pick", "trade_confirm", "trade_cancel"
        merge_peer_from_packet(packet)
        AnilLanRework::TradeSync.on_packet(packet)
      when "coop_item_offer", "coop_item_offer_result", "coop_item_commit", "coop_item_cancel"
        merge_peer_from_packet(packet)
        AnilLanRework::ItemSync.on_packet(packet)
      when "market_request_listings", "market_listings", "market_publish_pokemon", "market_publish_item",
           "market_purchase_pokemon", "market_purchase_item", "market_action_result", "market_payout"
        merge_peer_from_packet(packet)
        AnilLanRework::PlayerMarket.on_packet(packet)
      end
    end

    def merge_peer_from_packet(packet)
      peer_id = (packet["internal_id"] || packet["sender_id"] || packet["peer_id"]).to_s
      return if peer_id.empty? || peer_id == AnilLanRework.self_internal_id
      is_new_peer = !AnilLanRework.players.key?(peer_id)
      peer = (AnilLanRework.players[peer_id] ||= AnilLanRework::RemotePeer.new)
      peer.internal_id = peer_id
      peer.apply_state_hash(packet)
      peer.update_from_packet(packet)
      if is_new_peer
        AnilLanRework.add_popup("#{peer.name} entrou")
      end
      snapshot = [
        packet["type"].to_s,
        peer.map_id.to_i,
        peer.x.to_i,
        peer.y.to_i,
        peer.char_name.to_s,
        peer.battle_busy ? 1 : 0
      ].join("|")
      if is_new_peer || @peer_debug_snapshot[peer_id] != snapshot
        @peer_debug_snapshot[peer_id] = snapshot
        AnilLanRework.log("peer packet type=#{packet["type"]} peer=#{peer_id} map=#{peer.map_id} x=#{peer.x} y=#{peer.y} char=#{peer.char_name} busy=#{peer.battle_busy}")
      end
    end
  end
end

class << Graphics
  alias anil_rework_update update unless method_defined?(:anil_rework_update)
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
          AnilLanRework::BattleSync.update_pending_coop_invite unless $game_temp&.in_battle
        rescue => e
          AnilLanRework.log("graphics network update error #{e.class}: #{e.message}")
        ensure
          @anil_rework_updating = false
        end
      end
    end
    anil_rework_update
  end
end

if defined?(pbSpawnOnStepTaken) && !defined?(anil_rework_original_pbSpawnOnStepTaken)
  alias anil_rework_original_pbSpawnOnStepTaken pbSpawnOnStepTaken
  def pbSpawnOnStepTaken(repel_active)
    if AnilLanRework.enabled? && AnilLanRework.connected? && !AnilLanRework.host? && $game_map
      map_id = $game_map.map_id
      if AnilLanRework::WorldSync.authoritative_for?(map_id) ||
         AnilLanRework::WorldSync.host_reported_same_map_recent?(map_id)
        return
      end
    end
    anil_rework_original_pbSpawnOnStepTaken(repel_active)
  end
end

if defined?(Battle)
  class Battle
    attr_accessor :anil_rework_rng

    alias anil_rework_original_pbRandom pbRandom unless method_defined?(:anil_rework_original_pbRandom)
    alias anil_rework_original_pbAIRandom pbAIRandom if method_defined?(:pbAIRandom) && !method_defined?(:anil_rework_original_pbAIRandom)
    alias anil_rework_original_pbStartBattle pbStartBattle unless method_defined?(:anil_rework_original_pbStartBattle)
    alias anil_rework_original_pbStartBattleCore pbStartBattleCore unless method_defined?(:anil_rework_original_pbStartBattleCore)
    alias anil_rework_original_pbEndOfBattle pbEndOfBattle unless method_defined?(:anil_rework_original_pbEndOfBattle)
    alias anil_rework_original_pbItemMenu pbItemMenu unless method_defined?(:anil_rework_original_pbItemMenu)
    alias anil_rework_original_pbAutoChooseMove pbAutoChooseMove unless method_defined?(:anil_rework_original_pbAutoChooseMove)
    alias anil_rework_original_pbSwitchInBetween pbSwitchInBetween unless method_defined?(:anil_rework_original_pbSwitchInBetween)
    alias anil_rework_original_pbEORSwitch pbEORSwitch unless method_defined?(:anil_rework_original_pbEORSwitch)
    alias anil_rework_original_pbGetReplacementPokemonIndex pbGetReplacementPokemonIndex unless method_defined?(:anil_rework_original_pbGetReplacementPokemonIndex)
    alias anil_rework_original_pbGainExpOne pbGainExpOne unless method_defined?(:anil_rework_original_pbGainExpOne)
    alias anil_rework_original_pbUsePokeBallInBattle pbUsePokeBallInBattle unless method_defined?(:anil_rework_original_pbUsePokeBallInBattle)
    alias anil_rework_original_pbThrowPokeBall pbThrowPokeBall unless method_defined?(:anil_rework_original_pbThrowPokeBall)
    alias anil_rework_original_pbCaptureCalc pbCaptureCalc unless method_defined?(:anil_rework_original_pbCaptureCalc)
    alias anil_rework_original_pbAttackPhaseItems pbAttackPhaseItems unless method_defined?(:anil_rework_original_pbAttackPhaseItems)

    def pbRandom(x)
      if anil_rework_rng
        anil_rework_rng.rand(x)
      else
        anil_rework_original_pbRandom(x)
      end
    end

    def pbAIRandom(x)
      if anil_rework_rng
        anil_rework_rng.rand(x)
      else
        anil_rework_original_pbAIRandom(x)
      end
    end if method_defined?(:anil_rework_original_pbAIRandom)

    def rand(x = nil)
      if anil_rework_rng
        anil_rework_rng.rand(x)
      else
        Kernel.rand(x)
      end
    end

    def anil_rework_force_valid_coop_layout!(source = nil)
      ctx = AnilLanRework::BattleSync.active_context rescue nil
      return unless ctx && ctx.mode == :coop
      player_count = Array(@player).length
      return if player_count < 2

      foe_count = Array(@party2).compact.count do |pkmn|
        pkmn && (!pkmn.respond_to?(:able?) || pkmn.able?)
      end
      desired_rule = foe_count <= 1 ? "2v1" : "double"
      current_rule = "#{pbSideSize(0)}v#{pbSideSize(1)}"
      desired_size = desired_rule == "2v1" ? [2, 1] : [2, 2]
      return if @sideSizes == desired_size

      setBattleMode(desired_rule)
      begin
        $game_temp.battle_rules["size"] = desired_rule if defined?($game_temp) && $game_temp
      rescue
      end
      AnilLanRework.log("battle coop layout fix battle_id=#{ctx.battle_id} source=#{source} from=#{current_rule} to=#{desired_rule} foe_count=#{foe_count}")
    end

    def pbStartBattle(*args)
      anil_rework_force_valid_coop_layout!("pbStartBattle")
      anil_rework_original_pbStartBattle(*args)
    end

    def pbStartBattleCore(*args)
      ctx = AnilLanRework::BattleSync.active_context
      AnilLanRework.clear_skip_battle_evolution_once
      AnilLanRework::WorldSync.send_player_state if AnilLanRework.connected?
      if ctx
        self.anil_rework_rng = ctx.rng
        ctx.battle = self
        @battleAI = Battle::AI_LanCableRework.new(self) if ctx.mode == :pvp
        AnilLanRework.log("battle hook start battle_id=#{ctx.battle_id} client_index=#{ctx.client_index} mode=#{ctx.mode} rules=#{($game_temp&.battle_rules || {}).inspect} partner=#{$PokemonGlobal&.partner ? Array($PokemonGlobal.partner[3]).length : 0}")
        AnilLanRework::BattleSync.refresh_remote_party_battlers
      else
        self.anil_rework_rng = nil
      end
      anil_rework_original_pbStartBattleCore(*args)
    rescue => e
      AnilLanRework.log("battle hook error battle_id=#{ctx&.battle_id} error=#{e.class}: #{e}")
      begin
        bt = Array(e.backtrace).first(8)
        AnilLanRework.log("battle hook backtrace battle_id=#{ctx&.battle_id} trace=#{bt.join(' | ')}")
      rescue
      end
      raise
    end

    def pbEndOfBattle(*args)
      ctx = AnilLanRework::BattleSync.active_context
      if ctx && [:coop, :pvp].include?(ctx.mode)
        # Temporary multiplayer safeguard: skip post-battle evolution scenes.
        AnilLanRework.mark_skip_battle_evolution_once(ctx.mode)
      end
      result = anil_rework_original_pbEndOfBattle(*args)
      if ctx && AnilLanRework.connected?
        AnilLanRework.connection.send_packet("battle_end",
          "battle_id" => ctx.battle_id,
          "to_id"     => ctx.partner_id,
          "result"    => result
        )
        if ctx.mode == :coop && result == 1 # Victory in co-op
          AnilLanRework.log("Co-op victory detected, triggering sync and save")
          AnilLanRework::WorldSync.send_snapshot_if_host if AnilLanRework.host?
          if defined?(Game) && Game.respond_to?(:save)
            Game.save
          elsif defined?(SaveData) && SaveData.respond_to?(:save_to_file)
            SaveData.save_to_file(SaveData::FILE_PATH)
          end
        end
      end
      result
    ensure
      self.anil_rework_rng = nil
      ctx.battle = nil if ctx
      AnilLanRework::BattleSync.restore_local_pvp_party!("pbEndOfBattle") if ctx && ctx.mode == :pvp
      AnilLanRework::BattleSync.remove_partner if ctx && ctx.mode == :coop
      AnilLanRework::BattleSync.clear_context
      AnilLanRework::WorldSync.send_player_state if AnilLanRework.connected?
    end

    def pbGainExpOne(idxParty, defeatedBattler, numPartic, expShare, expAll, showMessages = true)
      pkmn = pbParty(0)[idxParty] rescue nil
      before_blob = pkmn ? AnilLanRework::Serializer.serialize_pokemon(pkmn) : nil
      before_level = pkmn ? pkmn.level.to_i : 0
      result = anil_rework_original_pbGainExpOne(idxParty, defeatedBattler, numPartic, expShare, expAll, showMessages)
      pkmn = pbParty(0)[idxParty] rescue nil
      after_blob = pkmn ? AnilLanRework::Serializer.serialize_pokemon(pkmn) : nil
      after_level = pkmn ? pkmn.level.to_i : before_level
      leveled_up = after_level > before_level
      if leveled_up && AnilLanRework.connected?
        ctx = AnilLanRework::BattleSync.active_context
        if ctx && ctx.mode == :coop
          party_sync = AnilLanRework::Serializer.serialize_party($player.party)
          AnilLanRework.connection.send_packet("battle_action",
            "to_id"      => ctx.partner_id,
            "battle_id"  => ctx.battle_id,
            "actions"    => [],
            "party_sync" => party_sync
          )
          AnilLanRework.log("coop level-up party_sync sent battle_id=#{ctx.battle_id} level=#{after_level}")
        end
      else
        AnilLanRework::BattleSync.sync_party_if_needed(before_blob, after_blob, false)
      end
      result
    end

    def pbItemMenu(idxBattler, firstAction)
      ctx = AnilLanRework::BattleSync.active_context
      if ctx && ctx.mode == :pvp
        pbDisplay(_INTL("A Mochila esta desativada no duelo LAN."))
        return false
      end
      anil_rework_original_pbItemMenu(idxBattler, firstAction)
    end

    def anil_rework_ball_context_for(user_index)
      ctx = AnilLanRework::BattleSync.active_context
      return nil unless ctx && ctx.mode == :coop
      local_slot, remote_slot = AnilLanRework::BattleSync.coop_slots_for(self)
      return nil if local_slot.nil? || remote_slot.nil?
      if user_index.to_i == remote_slot.to_i
        return {
          "battle_id"    => ctx.battle_id.to_s,
          "mode"         => "remote_mirror",
          "thrower_name" => AnilLanRework::BattleSync.remote_partner_name.to_s,
          "user_slot"    => remote_slot.to_i
        }
      end
      return {
        "battle_id" => ctx.battle_id.to_s,
        "mode"      => "local_authoritative",
        "user_slot" => local_slot.to_i
      } if user_index.to_i == local_slot.to_i
    rescue
      nil
    end

    def pbUsePokeBallInBattle(item, idxBattler, userBattler)
      @anil_rework_ball_context = anil_rework_ball_context_for(userBattler.index)
      anil_rework_original_pbUsePokeBallInBattle(item, idxBattler, userBattler)
    ensure
      @anil_rework_ball_context = nil
    end

    def pbCaptureCalc(pkmn, battler, catch_rate, ball)
      ball_ctx = @anil_rework_ball_context
      return anil_rework_original_pbCaptureCalc(pkmn, battler, catch_rate, ball) unless ball_ctx
      if ball_ctx["mode"].to_s == "remote_mirror"
        packet = AnilLanRework::BattleSync.wait_for_remote_capture_result(battler.index)
        if packet
          @criticalCapture = packet["critical"] == true
          shakes = packet["num_shakes"].to_i
          AnilLanRework.log("coop mirrored capture result battle_id=#{ball_ctx['battle_id']} battler=#{battler.index} shakes=#{shakes} critical=#{@criticalCapture}")
          return shakes
        end
        AnilLanRework.log("coop mirrored capture result timeout battle_id=#{ball_ctx['battle_id']} battler=#{battler.index}")
        return anil_rework_original_pbCaptureCalc(pkmn, battler, catch_rate, ball)
      end

      shakes = anil_rework_original_pbCaptureCalc(pkmn, battler, catch_rate, ball)
      if ball_ctx["mode"].to_s == "local_authoritative"
        critical = @criticalCapture == true
        AnilLanRework::BattleSync.send_coop_capture_result(
          "battler"    => battler.index.to_i,
          "ball"       => ball.to_s,
          "num_shakes" => shakes.to_i,
          "critical"   => critical
        )
        AnilLanRework.log("coop authoritative capture result battle_id=#{ball_ctx['battle_id']} battler=#{battler.index} ball=#{ball} shakes=#{shakes} critical=#{critical}")
      end
      shakes
    end

    def pbThrowPokeBall(idxBattler, ball, catch_rate = nil, showPlayer = false)
      remote_ball_ctx = @anil_rework_ball_context
      return anil_rework_original_pbThrowPokeBall(idxBattler, ball, catch_rate, showPlayer) unless remote_ball_ctx && remote_ball_ctx["mode"].to_s == "remote_mirror"

      battler = nil
      if opposes?(idxBattler)
        battler = @battlers[idxBattler]
      else
        battler = @battlers[idxBattler].pbDirectOpposing(true)
      end
      battler = battler.allAllies[0] if battler.fainted?

      item_name = GameData::Item.get(ball).name
      thrower_name = remote_ball_ctx["thrower_name"].to_s
      thrower_name = "Seu parceiro" if thrower_name.empty?
      throw_text = _INTL("{1} jogou {2}!", thrower_name, item_name)

      if battler.fainted?
        pbDisplay(throw_text)
        pbDisplay(_INTL("Mas nao havia alvo..."))
        return
      end
      pbDisplayBrief(throw_text)

      if trainerBattle? && !(GameData::Item.get(ball).is_snag_ball? && battler.shadowPokemon?)
        @scene.pbThrowAndDeflect(ball, 1)
        pbDisplay(_INTL("O Treinador bloqueou a Ball! Roubar Pokemon e errado!"))
        return
      end

      pkmn = battler.pokemon
      @criticalCapture = false
      num_shakes = pbCaptureCalc(pkmn, battler, catch_rate, ball)
      PBDebug.log("[Threw Pok Ball][Remote Mirror] #{item_name}, #{num_shakes} shakes (4=capture)")
      @scene.pbThrow(ball, num_shakes, @criticalCapture, battler.index, showPlayer)

      case num_shakes
      when 0
        pbDisplay(_INTL("Oh, nao! O Pokemon escapou!"))
        Battle::PokeBallEffects.onFailCatch(ball, self, battler)
      when 1
        pbDisplay(_INTL("Parece que ia pegar..."))
        Battle::PokeBallEffects.onFailCatch(ball, self, battler)
      when 2
        pbDisplay(_INTL("Quase!"))
        Battle::PokeBallEffects.onFailCatch(ball, self, battler)
      when 3
        pbDisplay(_INTL("Quase conseguiu!"))
        Battle::PokeBallEffects.onFailCatch(ball, self, battler)
      when 4
        pbDisplayBrief(_INTL("{1} capturou {2}!", thrower_name, pkmn.name))
        @scene.pbThrowSuccess
        pbRemoveFromParty(battler.index, battler.pokemonIndex)
        if Settings::GAIN_EXP_FOR_CAPTURE
          battler.captured = true
          pbGainExp
          battler.captured = false
        end
        battler.pbReset
        @decision = (trainerBattle?) ? 1 : 4 if pbAllFainted?(battler.index)
        Battle::PokeBallEffects.onCatch(ball, self, pkmn)
        pkmn.poke_ball = ball
        pkmn.makeUnmega if pkmn.mega?
        pkmn.makeUnprimal
        pkmn.update_shadow_moves if pkmn.shadowPokemon?
        pkmn.record_first_moves
        pkmn.forced_form = nil if MultipleForms.hasFunction?(pkmn.species, "getForm")
        @peer.pbOnLeavingBattle(self, pkmn, true, true)
        @scene.pbHideCaptureBall(idxBattler)
        AnilLanRework.log("remote mirror capture battle_id=#{remote_ball_ctx['battle_id']} thrower=#{thrower_name} species=#{pkmn.species}")
      end

      if num_shakes != 4
        @first_poke_ball = ball if !@poke_ball_failed
        @poke_ball_failed = true
      end
    end

    def anil_rework_choice_is_pokeball?(idx_battler)
      choice = @choices[idx_battler] rescue nil
      return false unless choice && choice[0] == :UseItem
      item_id = choice[1]
      return false if item_id.nil?
      GameData::Item.get(item_id).is_poke_ball?
    rescue
      false
    end

    def anil_rework_coop_item_priority
      ordered = pbPriority.dup
      initiator_slot = AnilLanRework::BattleSync.coop_initiator_slot_for(self)
      other_slot = AnilLanRework::BattleSync.coop_non_initiator_slot_for(self)
      return ordered if initiator_slot.nil? || other_slot.nil?
      return ordered unless anil_rework_choice_is_pokeball?(initiator_slot)
      return ordered unless anil_rework_choice_is_pokeball?(other_slot)

      initiator_battler = ordered.find { |b| b && b.index == initiator_slot }
      other_battler = ordered.find { |b| b && b.index == other_slot }
      return ordered unless initiator_battler && other_battler

      reordered = [initiator_battler]
      ordered.each do |battler|
        next if !battler
        next if battler.index == initiator_slot || battler.index == other_slot
        reordered << battler
      end
      reordered << other_battler
      AnilLanRework.log("coop item priority override battle_id=#{AnilLanRework::BattleSync.active_context&.battle_id} initiator_slot=#{initiator_slot} second_slot=#{other_slot}")
      reordered
    rescue => e
      AnilLanRework.log("coop item priority override error #{e.class}: #{e}")
      pbPriority.dup
    end

    def pbAttackPhaseItems
      ctx = AnilLanRework::BattleSync.active_context
      return anil_rework_original_pbAttackPhaseItems unless ctx && ctx.mode == :coop

      anil_rework_coop_item_priority.each do |b|
        next unless @choices[b.index][0] == :UseItem && !b.fainted?
        b.lastMoveFailed = false
        item = @choices[b.index][1]
        next if !item
        case GameData::Item.get(item).battle_use
        when 1, 2
          pbUseItemOnPokemon(item, @choices[b.index][2], b) if @choices[b.index][2] >= 0
        when 3
          pbUseItemOnBattler(item, @choices[b.index][2], b)
        when 4
          pbUsePokeBallInBattle(item, @choices[b.index][2], b)
        when 5
          pbUseItemInBattle(item, @choices[b.index][2], b)
        else
          next
        end
        return if @decision > 0
      end
      pbCalculatePriority if Settings::RECALCULATE_TURN_ORDER_AFTER_SPEED_CHANGES
    end

    def pbAutoChooseMove(idxBattler, *args)
      ctx = AnilLanRework::BattleSync.active_context
      return anil_rework_original_pbAutoChooseMove(idxBattler, *args) unless ctx && ctx.mode == :coop
      anil_rework_original_pbAutoChooseMove(idxBattler, *args)
    end

    def pbSwitchInBetween(idxBattler, checkLaxOnly = false, canCancel = false)
      ctx = AnilLanRework::BattleSync.active_context
      return anil_rework_original_pbSwitchInBetween(idxBattler, checkLaxOnly, canCancel) unless ctx

      if ctx.mode == :coop
        local_slot, remote_slot = AnilLanRework::BattleSync.coop_slots_for(self)
        if idxBattler == local_slot
          AnilLanRework.log("coop local switch prompt battle_id=#{ctx.battle_id} battler=#{idxBattler} local_slot=#{local_slot.inspect} remote_slot=#{remote_slot.inspect}")
          choice = anil_rework_original_pbSwitchInBetween(idxBattler, checkLaxOnly, canCancel)
          AnilLanRework::BattleSync.send_switch_choice(self, idxBattler, choice) if choice && choice >= 0
          return choice
        elsif idxBattler == remote_slot
          AnilLanRework.log("coop remote switch wait battle_id=#{ctx.battle_id} battler=#{idxBattler} local_slot=#{local_slot.inspect} remote_slot=#{remote_slot.inspect}")
          packet = AnilLanRework::BattleSync.wait_for_remote_switch(0)
          if packet
            return if !packet["switch_index"] && !packet["switch_relative"]
            if packet.key?("switch_relative")
              translated = AnilLanRework::BattleSync.coop_absolute_party_index_for(self, idxBattler, packet["switch_relative"])
              AnilLanRework.log("coop remote switch recv battle_id=#{ctx.battle_id} battler=#{idxBattler} raw=#{packet['switch_index'].inspect} relative=#{packet['switch_relative'].inspect} translated=#{translated.inspect}")
              return translated
            end
            AnilLanRework.log("coop remote switch recv battle_id=#{ctx.battle_id} battler=#{idxBattler} raw=#{packet['switch_index'].inspect} relative=nil translated=#{packet['switch_index'].to_i}")
            return packet["switch_index"].to_i if packet["switch_index"]
          end
          AnilLanRework.log("coop remote switch timeout fallback battle_id=#{ctx.battle_id}")
        end
        return anil_rework_original_pbSwitchInBetween(idxBattler, checkLaxOnly, canCancel)
      end

      return anil_rework_original_pbSwitchInBetween(idxBattler, checkLaxOnly, canCancel) unless ctx.mode == :pvp

      if pbOwnedByPlayer?(idxBattler)
        choice = anil_rework_original_pbSwitchInBetween(idxBattler, checkLaxOnly, canCancel)
        if choice && choice >= 0
          unless AnilLanRework::BattleSync.pvp_party_index_allowed?(self, idxBattler, choice)
            AnilLanRework.log("pvp local switch rejected battle_id=#{ctx.battle_id} battler=#{idxBattler} party_index=#{choice}")
            return (canCancel ? -1 : nil)
          end
          AnilLanRework::BattleSync.send_switch_choice(self, idxBattler, choice)
        elsif !canCancel
          AnilLanRework.log("switch canceled unexpectedly battle_id=#{ctx.battle_id}")
        end
        return choice
      end

      remote_order = begin
        pbGetOpposingIndicesInOrder(0).reverse
      rescue
        [idxBattler]
      end
      slot = remote_order.index(idxBattler) || 0
      packet = AnilLanRework::BattleSync.wait_for_remote_switch(slot)
      if packet && packet["switch_index"]
        choice = packet["switch_index"].to_i
        if AnilLanRework::BattleSync.pvp_party_index_allowed?(self, idxBattler, choice)
          return choice
        end
        AnilLanRework.log("pvp remote switch rejected battle_id=#{ctx.battle_id} battler=#{idxBattler} party_index=#{choice}")
        return nil
      end

      AnilLanRework.log("remote switch timeout fallback battle_id=#{ctx.battle_id} slot=#{slot}")
      anil_rework_original_pbSwitchInBetween(idxBattler, checkLaxOnly, canCancel)
    end

    def pbGetReplacementPokemonIndex(idxBattler, random = false)
      ctx = AnilLanRework::BattleSync.active_context
      return anil_rework_original_pbGetReplacementPokemonIndex(idxBattler, random) unless ctx && random

      is_local = false
      if ctx.mode == :pvp
        is_local = pbOwnedByPlayer?(idxBattler)
      elsif ctx.mode == :coop
        local_slot, remote_slot = AnilLanRework::BattleSync.coop_slots_for(self)
        if idxBattler == local_slot
          is_local = true
        elsif idxBattler == remote_slot
          is_local = false
        else
          is_local = AnilLanRework::BattleSync.authoritative_text_sender?(ctx)
        end
      end

      if is_local
        choice = anil_rework_original_pbGetReplacementPokemonIndex(idxBattler, random)
        AnilLanRework::BattleSync.send_forced_switch_packet(idxBattler, choice) if choice && choice >= 0
        return choice
      else
        packet = AnilLanRework::BattleSync.wait_for_remote_forced_switch(idxBattler)
        if packet
          return packet["idxParty"].to_i
        end
        return anil_rework_original_pbGetReplacementPokemonIndex(idxBattler, random)
      end
    end

    def pbEORSwitch(favorDraws = false)
      ctx = AnilLanRework::BattleSync.active_context
      return anil_rework_original_pbEORSwitch(favorDraws) unless ctx

      if ctx.mode == :coop
        return if @decision > 0 && !favorDraws
        return if @decision == 5 && favorDraws
        pbJudge
        return if @decision > 0

        loop do
          switched = []
          local_slot, remote_slot = AnilLanRework::BattleSync.coop_slots_for(self)
          order = []
          order << local_slot if !local_slot.nil?
          order << remote_slot if !remote_slot.nil? && remote_slot != local_slot
          @battlers.compact.map(&:index).sort.each do |idx|
            order << idx unless order.include?(idx)
          end
          AnilLanRework.log("coop eor switch battle_id=#{ctx.battle_id} order=#{order.inspect} local=#{local_slot.inspect} remote=#{remote_slot.inspect}")

          order.each do |idx_battler|
            battler = @battlers[idx_battler]
            next if !battler || !battler.fainted?
            next if !pbCanChooseNonActive?(idx_battler)
            idx_party_new = pbSwitchInBetween(idx_battler)
            next if idx_party_new.nil? || idx_party_new < 0
            AnilLanRework.log("coop eor switch apply battle_id=#{ctx.battle_id} battler=#{idx_battler} party_index=#{idx_party_new}")
            pbRecallAndReplace(idx_battler, idx_party_new)
            switched << idx_battler
          end

          break if switched.empty?
          pbOnBattlerEnteringBattle(switched)
        end
        return
      end

      return anil_rework_original_pbEORSwitch(favorDraws) unless ctx.mode == :pvp

      return if @decision > 0 && !favorDraws
      return if @decision == 5 && favorDraws
      pbJudge
      return if @decision > 0

      switched = []
      loop do
        switched.clear
        battlers = []
        order = AnilLanRework::CableOrder.pokemon_order(ctx.client_index)
        order.each_with_index do |ordered_index, i|
          battlers[i] = @battlers[ordered_index]
        end
        battlers.each do |battler|
          next if !battler || !battler.fainted?
          idx_battler = battler.index
          next if !pbCanChooseNonActive?(idx_battler)
          idx_party_new = pbSwitchInBetween(idx_battler)
          next if idx_party_new.nil? || idx_party_new < 0
          pbRecallAndReplace(idx_battler, idx_party_new)
          switched << idx_battler
        end
        break if switched.empty?
        pbOnBattlerEnteringBattle(switched)
      end
    end
  end
end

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
      alias anil_freeze_patch_original_wait_for_remote_foe_turn wait_for_remote_foe_turn unless method_defined?(:anil_freeze_patch_original_wait_for_remote_foe_turn)
      alias anil_freeze_patch_original_wait_for_remote_manual_lock wait_for_remote_manual_lock unless method_defined?(:anil_freeze_patch_original_wait_for_remote_manual_lock)
      alias anil_freeze_patch_original_wait_for_remote_turn wait_for_remote_turn unless method_defined?(:anil_freeze_patch_original_wait_for_remote_turn)
      alias anil_freeze_patch_original_wait_for_remote_turn_hash wait_for_remote_turn_hash unless method_defined?(:anil_freeze_patch_original_wait_for_remote_turn_hash)
      alias anil_freeze_patch_original_wait_for_remote_switch wait_for_remote_switch unless method_defined?(:anil_freeze_patch_original_wait_for_remote_switch)
      alias anil_freeze_patch_original_send_manual_lock_state send_manual_lock_state unless method_defined?(:anil_freeze_patch_original_send_manual_lock_state)
      alias anil_freeze_patch_original_apply_remote_manual_lock_packet apply_remote_manual_lock_packet unless method_defined?(:anil_freeze_patch_original_apply_remote_manual_lock_packet)
      alias anil_freeze_patch_original_send_pvp_turn_hash send_pvp_turn_hash unless method_defined?(:anil_freeze_patch_original_send_pvp_turn_hash)
      alias anil_freeze_patch_original_queue_remote_turn_hash queue_remote_turn_hash unless method_defined?(:anil_freeze_patch_original_queue_remote_turn_hash)
      alias anil_freeze_patch_original_flush_remote_status_events flush_remote_status_events unless method_defined?(:anil_freeze_patch_original_flush_remote_status_events)
      alias anil_freeze_patch_original_sync_message_step sync_message_step unless method_defined?(:anil_freeze_patch_original_sync_message_step)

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

      def wait_for_remote_hp_event(idx_battler, hp_kind)
        with_battle_wait do
          started, effective_timeout, absolute_deadline = anil_freeze_patch_wait_deadlines(AnilLanRework::TURN_TIMEOUT)
          loop do
            packet = extract_valid_remote_hp_event(idx_battler, hp_kind)
            return packet if packet
            return nil unless AnilLanRework.connected?
            if remote_manual_lock?
              started = Time.now.to_f
            end
            if anil_freeze_patch_wait_timed_out?(started, effective_timeout, absolute_deadline)
              AnilLanRework.log(
                "battle hp wait timeout #{anil_freeze_patch_context_details} battler=#{idx_battler} kind=#{hp_kind} " \
                "manual_lock=#{remote_manual_lock?} absolute=#{Time.now.to_f >= absolute_deadline}"
              )
              return nil
            end
            AnilLanRework.connection.tick
            AnilLanRework.connection.drain { |remote_packet| AnilLanRework::Router.route_packet(remote_packet) }
            flush_remote_party_refresh
            flush_remote_status_events_safe
            packet = extract_valid_remote_hp_event(idx_battler, hp_kind)
            return packet if packet
            if @active_context && !@active_context.pending_status_events.empty?
              AnilLanRework.log("battle hp wait skip by status battle_id=#{@active_context&.battle_id} battler=#{idx_battler} kind=#{hp_kind}")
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
            return nil if Time.now.to_f - started >= AnilLanRework::TURN_TIMEOUT
            pump_network
            flush_remote_party_refresh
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
            if remote_manual_lock?
              started = Time.now.to_f
            end
            if anil_freeze_patch_wait_timed_out?(started, effective_timeout, absolute_deadline)
              AnilLanRework.log(
                "battle capture wait timeout #{anil_freeze_patch_context_details} battler=#{idx_battler} " \
                "manual_lock=#{remote_manual_lock?} absolute=#{Time.now.to_f >= absolute_deadline}"
              )
              return nil
            end
            pump_network
            flush_remote_party_refresh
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

      def wait_for_remote_turn(expected_turn = nil)
        started, effective_timeout, absolute_deadline = anil_freeze_patch_wait_deadlines(AnilLanRework::TURN_TIMEOUT)
        base_text = wait_text_for_remote_turn
        viewport, window = build_wait_window(base_text)
        anil_freeze_patch_log_pvp_wait("pvp wait remote turn start", "turn=#{expected_turn} timeout=#{effective_timeout}")
        with_battle_wait do
          loop do
            pump_network
            flush_remote_party_refresh
            packet = next_remote_turn(expected_turn)
            if packet
              choices = Array(packet["choices"]).length
              anil_freeze_patch_log_pvp_wait("pvp wait remote turn recv", "turn=#{packet['turn']} choices=#{choices}")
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
                "expected_turn=#{expected_turn} pending_turns=#{@active_context&.pending_turns&.length || 0} manual_lock=#{remote_manual_lock?} absolute=#{Time.now.to_f >= absolute_deadline}"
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

      def sync_message_step(message = nil)
        with_battle_wait { anil_freeze_patch_original_sync_message_step(message) }
      end
    end
  end
end

unless defined?(LanCableReworkServer) && LanCableReworkServer.method_defined?(:anil_freeze_patch_reuseaddr_applied)
  class LanCableReworkServer
    alias anil_freeze_patch_original_run run unless method_defined?(:anil_freeze_patch_original_run)

    def initialize(bind_ip = "0.0.0.0")
      @bind_ip = bind_ip
      @clients = {}
      @mutex = Mutex.new
      @host_id = nil
      @session_token = nil
      @last_snapshot = nil
      @server_socket = nil
      @discovery_socket = nil
      @host_machine_name = begin Socket.gethostname.to_s rescue "Host" end
    end

    def anil_freeze_patch_reuseaddr_applied
      true
    end

    def run
      unless @server_socket
        @server_socket = TCPServer.new("0.0.0.0", AnilLanRework::SERVER_PORT)
        @server_socket.setsockopt(Socket::SOL_SOCKET, Socket::SO_REUSEADDR, true) rescue nil
      end
      start_discovery_listener
      AnilLanRework.log("embedded server listening on ALL (0.0.0.0) port=#{AnilLanRework::SERVER_PORT} advertising=#{@bind_ip} (freeze-patch)")
      loop do
        socket = @server_socket.accept
        Thread.new(socket) { |client_socket| handle_client(client_socket) }
      end
    end
  end
end

AnilLanRework.log("AnilLanRework_BattleFreezePatch loaded OK")

class PokemonEncounters
  alias anil_rework_original_have_double_wild_battle? have_double_wild_battle? unless method_defined?(:anil_rework_original_have_double_wild_battle?)

  def have_double_wild_battle?
    return anil_rework_original_have_double_wild_battle? unless AnilLanRework.connected?
    return false if $game_temp.force_single_battle
    return false if pbInSafari?
    return false if $player.able_pokemon_count <= 1
    return rand(100) < AnilLanRework::MULTIPLAYER_DOUBLE_WILD_CHANCE
  end
end

if defined?(WildBattle)
  class << WildBattle
    alias anil_rework_original_start start unless method_defined?(:anil_rework_original_start)

    def start(*args, can_override: false)
      AnilLanRework::BattleSync.sanitize_injected_partner_state!("WildBattle.start") if AnilLanRework.enabled?
      if AnilLanRework.enabled? && AnilLanRework::BattleSync.suppress_local_wild_battle?
        AnilLanRework.log("wild battle suppressed on remote authoritative map map_id=#{$game_map&.map_id}")
        return nil
      end
      return anil_rework_original_start(*args, can_override: can_override) unless AnilLanRework.connected?
      return anil_rework_original_start(*args, can_override: can_override) if AnilLanRework::BattleSync.active_context
      peer = AnilLanRework::BattleSync.partner_on_same_map
      return anil_rework_original_start(*args, can_override: can_override) unless peer

      foe_party = begin
        generate_foes(*args)
      rescue
        []
      end
      coop = AnilLanRework::BattleSync.request_coop_battle(
        kind: :wild,
        foe_party: foe_party,
        can_override: can_override
      )
      if coop.is_a?(Hash)
        AnilLanRework::BattleSync.ensure_wild_rule(foe_party)
      elsif coop == false
        AnilLanRework.log("wild battle blocked peer unavailable peer=#{peer.internal_id} busy=#{peer.battle_busy == true} menu=#{peer.menu_open == true}")
        return nil
      elsif coop == :declined
        AnilLanRework::BattleSync.sanitize_injected_partner_state!("wild_declined_fallback")
        setBattleRule("nopartner") rescue nil
        AnilLanRework.log("wild battle local decline fallback peer=#{peer.internal_id} busy=#{peer.battle_busy == true}")
      else
        AnilLanRework.log("wild battle local fallback peer=#{peer.internal_id} busy=#{peer.battle_busy == true}")
      end
      foe_party.empty? ? anil_rework_original_start(*args, can_override: can_override) :
                        anil_rework_original_start(*foe_party, can_override: can_override)
    end
  end
end

if defined?(pbBattleOnStepTaken) && !defined?(anil_rework_original_pbBattleOnStepTaken)
  alias anil_rework_original_pbBattleOnStepTaken pbBattleOnStepTaken
  def pbBattleOnStepTaken(repel_active)
    AnilLanRework::BattleSync.sanitize_injected_partner_state!("pbBattleOnStepTaken") if AnilLanRework.enabled?
    if AnilLanRework.enabled? && AnilLanRework::BattleSync.suppress_local_wild_battle?
      AnilLanRework.log("step encounter suppressed on remote authoritative map map_id=#{$game_map&.map_id}")
      return
    end
    anil_rework_original_pbBattleOnStepTaken(repel_active)
  end
end

if defined?(pbEncounter) && !defined?(anil_rework_original_pbEncounter)
  alias anil_rework_original_pbEncounter pbEncounter
  def pbEncounter(enc_type, only_single = true)
    AnilLanRework::BattleSync.sanitize_injected_partner_state!("pbEncounter") if AnilLanRework.enabled?
    if AnilLanRework.enabled? && AnilLanRework::BattleSync.suppress_local_wild_battle?
      AnilLanRework.log("direct encounter suppressed on remote authoritative map enc_type=#{enc_type}")
      return false
    end
    anil_rework_original_pbEncounter(enc_type, only_single)
  end
end

if defined?(TrainerBattle)
  class << TrainerBattle
    alias anil_rework_original_start start unless method_defined?(:anil_rework_original_start)
    alias anil_rework_original_start_core start_core unless method_defined?(:anil_rework_original_start_core)

    def start(*args)
      return anil_rework_original_start(*args) unless AnilLanRework.connected?
      return anil_rework_original_start(*args) if AnilLanRework::BattleSync.active_context
      peer = AnilLanRework::BattleSync.partner_on_same_map
      return anil_rework_original_start(*args) unless peer

      foe_trainers, = begin
        generate_foes(*args)
      rescue
        [nil]
      end
      coop = AnilLanRework::BattleSync.request_coop_battle(
        kind: :trainer,
        foe_trainers: foe_trainers
      )
      if coop == :declined
        AnilLanRework::BattleSync.sanitize_injected_partner_state!("trainer_declined_fallback")
        setBattleRule("nopartner") rescue nil
        return anil_rework_original_start(*args)
      end
      return anil_rework_original_start(*args) unless coop

      AnilLanRework::BattleSync.ensure_trainer_rule
      anil_rework_original_start(*args)
    end
  end
end

if defined?(BattleCreationHelperMethods)
  class << BattleCreationHelperMethods
    alias anil_rework_original_partner_can_participate partner_can_participate? unless method_defined?(:anil_rework_original_partner_can_participate)
    alias anil_rework_original_set_up_player_trainers set_up_player_trainers unless method_defined?(:anil_rework_original_set_up_player_trainers)
    alias anil_rework_original_prepare_battle prepare_battle unless method_defined?(:anil_rework_original_prepare_battle)
  end

  def BattleCreationHelperMethods.partner_can_participate?(foe_party)
    ctx = AnilLanRework::BattleSync.active_context rescue nil
    if ctx && ctx.mode == :coop && $PokemonGlobal&.partner && Array($PokemonGlobal.partner[3]).length > 0
      return true
    end
    anil_rework_original_partner_can_participate(foe_party)
  end

  def BattleCreationHelperMethods.set_up_player_trainers(foe_party)
    ctx = AnilLanRework::BattleSync.active_context rescue nil
    if ctx && ctx.mode == :pvp && !Array(ctx.local_party_blob).empty?
      local_party = AnilLanRework::BattleSync.selected_pvp_party(ctx)
      if !local_party.empty?
        result = [[$player], [], local_party, [0]]
        AnilLanRework.log("pvp setup battle_id=#{ctx.battle_id} local_party=#{AnilLanRework::BattleSync.party_species_names(local_party).inspect} foe_party=#{AnilLanRework::BattleSync.party_species_names(foe_party).inspect} custom=#{AnilLanRework::BattleSync.custom_duel_rules?(ctx.rules)} rule=#{($game_temp.battle_rules['size'] rescue nil).inspect} trainers=1")
        return result
      end
    end
    if ctx && ctx.mode == :coop
      peer = AnilLanRework.players[ctx.partner_id.to_s] rescue nil
      partner_party = Array($PokemonGlobal.partner && $PokemonGlobal.partner[3])
      AnilLanRework.log("coop setup entry battle_id=#{ctx.battle_id} partner_global=#{partner_party.length} peer_blob=#{Array(peer&.party_blob).length} foe_party=#{Array(foe_party).length}")
      if partner_party.empty? && peer
        hydrated_party = AnilLanRework::Serializer.deserialize_party(peer.party_blob)
        if !hydrated_party.empty?
          trainer_type = AnilLanRework.trainer_type_for_character(peer.char_name, GameData::TrainerType.keys.first)
          trainer_name = peer.name.to_s.empty? ? "Parceiro" : peer.name.to_s
          $PokemonGlobal.partner = [trainer_type, trainer_name, rand(65_535), hydrated_party]
          partner_party = hydrated_party
          AnilLanRework.log("coop partner rehydrated battle_id=#{ctx.battle_id} party_size=#{hydrated_party.length}")
        else
          AnilLanRework.log("coop partner rehydrate skipped battle_id=#{ctx.battle_id} empty_blob=true")
        end
      end
      if !partner_party.empty?
        trainer_type = ($PokemonGlobal.partner && $PokemonGlobal.partner[0]) || GameData::TrainerType.keys.first
        trainer_name = ($PokemonGlobal.partner && $PokemonGlobal.partner[1]).to_s
        trainer_name = peer.name.to_s if trainer_name.empty? && peer
        trainer_name = "Parceiro" if trainer_name.empty?
        trainer_id = ($PokemonGlobal.partner && $PokemonGlobal.partner[2]) || rand(65_535)
        ally = begin
          NPCTrainer.new(trainer_name, trainer_type)
        rescue
          Trainer.new(trainer_name, trainer_type)
        end
        ally.id = trainer_id if ally.respond_to?(:id=)
        ally.party = partner_party
        ally_items = []
        ally_items[1] = ally.items.clone rescue nil
        pokemon_array = []
        $player.party.each { |pkmn| pokemon_array << pkmn }
        party_starts = [0, pokemon_array.length]
        partner_party.each { |pkmn| pokemon_array << pkmn }
        
        foe_len = Array(foe_party).length
        desired_rule = foe_len >= 2 ? "2v#{[foe_len, 3].min}" : "double"
        current_rule = ($game_temp.battle_rules["size"] || "").to_s.downcase
        if current_rule.empty? || current_rule == "single" || current_rule.start_with?("1v")
          setBattleRule(desired_rule)
          AnilLanRework.log("coop setup override size battle_id=#{ctx.battle_id} from=#{current_rule.inspect} to=#{desired_rule}")
        end
        
        result = [[$player, ally], ally_items, pokemon_array, party_starts]
        AnilLanRework.log("coop setup trainers battle_id=#{ctx.battle_id} foe_party=#{Array(foe_party).length} partner_party=#{partner_party.length} rule=#{($game_temp.battle_rules['size'] rescue nil).inspect} forced=true")
        AnilLanRework.log("coop setup result battle_id=#{ctx.battle_id} trainers=#{result[0].length} party_size=#{result[2].length} starts=#{result[3].inspect}")
        return result
      end
      AnilLanRework.log("coop setup trainers battle_id=#{ctx.battle_id} foe_party=#{Array(foe_party).length} partner_party=#{partner_party.length} rule=#{($game_temp.battle_rules['size'] rescue nil).inspect} forced=false")
    end

    result = anil_rework_original_set_up_player_trainers(foe_party)

    if ctx && ctx.mode == :coop
      trainers, _ally_items, player_party, party_starts = result
      AnilLanRework.log("coop setup result battle_id=#{ctx.battle_id} trainers=#{Array(trainers).length} party_size=#{Array(player_party).length} starts=#{Array(party_starts).inspect}")
    end
    result
  end

  def BattleCreationHelperMethods.prepare_battle(battle)
    anil_rework_original_prepare_battle(battle)
    battle.anil_rework_force_valid_coop_layout!("prepare_battle") if battle.respond_to?(:anil_rework_force_valid_coop_layout!)
  end
end

if defined?(Battle) && defined?(Battle::AI)
  class Battle::AI
    alias anil_rework_original_pbDefaultChooseEnemyCommand pbDefaultChooseEnemyCommand unless method_defined?(:anil_rework_original_pbDefaultChooseEnemyCommand)

    def pbDefaultChooseEnemyCommand(idxBattler, *args, **kwargs, &block)
      ctx = AnilLanRework::BattleSync.active_context
      if ctx && ctx.mode == :coop
        if (@battle.opposes?(idxBattler) rescue false)
          return anil_rework_original_pbDefaultChooseEnemyCommand(idxBattler, *args, **kwargs, &block)
        end

        local_slot, remote_slot = AnilLanRework::BattleSync.coop_slots_for(@battle)
        AnilLanRework.log("coop ai enter battle_id=#{ctx.battle_id} idxBattler=#{idxBattler} local_slot=#{local_slot.inspect} remote_slot=#{remote_slot.inspect} owned=#{@battle.pbOwnedByPlayer?(idxBattler) rescue 'err'}")
        if remote_slot.nil?
          AnilLanRework.log("coop ai no remote slot battle_id=#{ctx.battle_id} idxBattler=#{idxBattler} battlers=[#{AnilLanRework::BattleSync.coop_slots_debug(@battle)}]")
        elsif idxBattler == remote_slot
          AnilLanRework.log("coop ai slot match battle_id=#{ctx.battle_id} local_slot=#{local_slot} remote_slot=#{remote_slot} battlers=[#{AnilLanRework::BattleSync.coop_slots_debug(@battle)}]")
        end
        if idxBattler == remote_slot
          existing_choice = @battle.choices[idxBattler] rescue nil
          if existing_choice && existing_choice[0] != :None
            AnilLanRework.log("coop ai remote already registered battle_id=#{ctx.battle_id} remote_slot=#{idxBattler} kind=#{existing_choice[0]}")
            return
          end
          my_choice = @battle.choices[local_slot]
          if !my_choice || my_choice[0] == :None
            wait_until = Time.now.to_f + 0.25
            while Time.now.to_f < wait_until
              Graphics.update
              Input.update
              my_choice = @battle.choices[local_slot]
              break if my_choice && my_choice[0] != :None
            end
          end

          action = if my_choice && my_choice[0] != :None
                     AnilLanRework::BattleSync.serialize_coop_choice(@battle, local_slot)
                   else
                     { "kind" => "None" }
                   end
          AnilLanRework.log("coop ai send action battle_id=#{ctx.battle_id} local_slot=#{local_slot} remote_slot=#{remote_slot} kind=#{action['kind']}")
          AnilLanRework::BattleSync.send_battle_action([action])

          remote_actions = AnilLanRework::BattleSync.wait_for_remote_actions("Aguardando parceiro...")
          if remote_actions && remote_actions[0]
            AnilLanRework.log("coop ai recv action battle_id=#{ctx.battle_id} remote_slot=#{idxBattler} kind=#{remote_actions[0]['kind']}")
            AnilLanRework::BattleSync.apply_remote_action(@battle, idxBattler, remote_actions[0])
            return
          end

          AnilLanRework.log("coop ai timeout fallback battle_id=#{ctx.battle_id} remote_slot=#{idxBattler}")
        end
      end
      anil_rework_original_pbDefaultChooseEnemyCommand(idxBattler, *args, **kwargs, &block)
    end
  end

  class Battle::AI_LanCableRework < Battle::AI
    def pbDefaultChooseEnemyCommand(index)
      ctx = AnilLanRework::BattleSync.active_context
      return super unless ctx && ctx.mode == :pvp
      return if @battle.instance_variable_get(:@anil_rework_pvp_turn_synced)

      their_indices = begin
        @battle.pbGetOpposingIndicesInOrder(0).reverse
      rescue
        [index]
      end

      # Exchange the whole remote turn on the first AI hook that actually runs.
      # Automatic turns such as Rollout/Outrage may skip later hooks entirely,
      # and the command-phase fallback below covers the case where every foe is
      # locked and no AI hook runs this round.
      if AnilLanRework::BattleSync.sync_pvp_turn_bundle(@battle, "enemy_hook_#{index}")
        @battle.instance_variable_set(:@anil_rework_pvp_turn_synced, true)
        return
      end

      AnilLanRework.log("battle_turn timeout fallback battle_id=#{ctx.battle_id}")
      @battle.instance_variable_set(:@anil_rework_pvp_turn_synced, true)
      their_indices.each { |enemy_index| super(enemy_index) }
    end
  end
end

if defined?(pbEvolutionCheck) && !defined?(anil_rework_multiplayer_original_pbEvolutionCheck)
  alias anil_rework_multiplayer_original_pbEvolutionCheck pbEvolutionCheck

  def pbEvolutionCheck(*args)
    if AnilLanRework.skip_battle_evolution_once?
      mode = AnilLanRework.skip_battle_evolution_mode || :multiplayer
      AnilLanRework.log("battle evolution sync restored mode=#{mode}")
      AnilLanRework.clear_skip_battle_evolution_once
    end
    AnilLanRework::BattleSync.with_manual_lock("evolution") do
      anil_rework_multiplayer_original_pbEvolutionCheck(*args)
    end
  end
end

if defined?(Battle)
  class Battle
    alias anil_rework_original_pbCommandPhase pbCommandPhase unless method_defined?(:anil_rework_original_pbCommandPhase)
    alias anil_rework_original_pbCommandPhaseLoop pbCommandPhaseLoop unless method_defined?(:anil_rework_original_pbCommandPhaseLoop)
    alias anil_rework_original_pbCommandMenu pbCommandMenu unless method_defined?(:anil_rework_original_pbCommandMenu)
    alias anil_rework_original_pbFightMenu pbFightMenu unless method_defined?(:anil_rework_original_pbFightMenu)
    alias anil_rework_original_pbSetUpSides pbSetUpSides unless method_defined?(:anil_rework_original_pbSetUpSides)
    alias anil_rework_original_pbStartBattleSendOut pbStartBattleSendOut unless method_defined?(:anil_rework_original_pbStartBattleSendOut)
    alias anil_rework_original_pbBattleLoop pbBattleLoop unless method_defined?(:anil_rework_original_pbBattleLoop)

    def pbCommandPhase(*args)
      ctx = AnilLanRework::BattleSync.active_context
      if ctx && ctx.mode == :pvp && AnilLanRework.connected?
        instance_variable_set(:@anil_rework_pvp_turn_synced, false)
      end

      AnilLanRework::BattleSync.wait_for_remote_manual_lock("Aguardando parceiro...") rescue nil

      result = anil_rework_original_pbCommandPhase(*args)

      if ctx && ctx.mode == :pvp && AnilLanRework.connected? && !instance_variable_get(:@anil_rework_pvp_turn_synced)
        return result if @decision != 0 # Battle ended
        # Automatic turns can skip the AI hook entirely, so exchange the turn
        # bundle here if nothing synced during the normal command loop.
        AnilLanRework.log("pvp: forcing turn sync (command_phase_fallback) battle_id=#{ctx.battle_id}")
        AnilLanRework::BattleSync.sync_pvp_turn_bundle(self, "command_phase_fallback")
        instance_variable_set(:@anil_rework_pvp_turn_synced, true)
      end
      result
    end

    def anil_wait_for_remote_command_phase_unlock(ctx = nil)
      ctx ||= AnilLanRework::BattleSync.active_context
      return false unless ctx && ctx.mode == :coop && AnilLanRework.connected?
      return false if AnilLanRework::BattleSync.local_manual_lock?(ctx)
      waited = false
      loop do
        break unless AnilLanRework::BattleSync.remote_manual_lock?(ctx)
        waited = true
        AnilLanRework.log(
          "coop command phase blocked by manual lock battle_id=#{ctx.battle_id} reason=#{ctx.instance_variable_get(:@anil_remote_manual_reason) || 'none'}"
        )
        AnilLanRework::BattleSync.wait_for_remote_manual_lock(
          AnilLanRework::BattleSync.manual_wait_text
        ) rescue nil
        AnilLanRework::BattleSync.pump_network rescue nil
        break unless AnilLanRework.connected?
      end
      if @decision == 0
        synced = AnilLanRework::BattleSync.sync_coop_command_phase_ready(self)
        waited ||= synced
      end
      waited
    rescue
      false
    end

    def pbCommandPhaseLoop(isPlayer, *args)
      ctx = AnilLanRework::BattleSync.active_context
      if ctx && ctx.mode == :coop && !isPlayer
        foe_indices = @battlers.compact.map(&:index).select do |idx|
          (opposes?(idx) rescue false) && @choices[idx][0] == :None && pbCanShowCommands?(idx)
        end
        return if foe_indices.empty?

        if ctx.client_index.to_i == 0
          result = anil_rework_original_pbCommandPhaseLoop(isPlayer, *args)
          actions = foe_indices.map do |idx|
            { "battler" => idx, "action" => AnilLanRework::BattleSync.serialize_coop_choice(self, idx) }
          end
          action_summary = actions.map { |entry| "#{entry['battler']}:#{entry['action']['kind']}" }.join(",")
          AnilLanRework.log("coop foe turn authoritative battle_id=#{ctx.battle_id} actions=#{action_summary}")
          AnilLanRework::BattleSync.send_coop_foe_turn(actions, ctx.rng.snapshot)
          return result
        end

        packet = AnilLanRework::BattleSync.wait_for_remote_foe_turn
        if packet
          ctx.rng.restore(packet["rng"]) if packet["rng"].is_a?(Hash)
          Array(packet["actions"]).each do |entry|
            next unless entry.is_a?(Hash)
            idx = entry["battler"].to_i
            next unless foe_indices.include?(idx)
            action = entry["action"]
            AnilLanRework.log("coop foe turn mirrored battle_id=#{ctx.battle_id} battler=#{idx} kind=#{action.is_a?(Hash) ? action['kind'] : action.inspect}")
            AnilLanRework::BattleSync.apply_remote_action(self, idx, action)
          end
          return
        end

        AnilLanRework.log("coop foe turn timeout battle_id=#{ctx.battle_id}")
        return anil_rework_original_pbCommandPhaseLoop(isPlayer, *args)
      end

      if ctx && ctx.mode == :coop && isPlayer
        local_slot, remote_slot = AnilLanRework::BattleSync.coop_slots_for(self)
        actioned = []
        idxBattler = -1
        loop do
          break if @decision != 0
          idxBattler += 1
          break if idxBattler >= @battlers.length
          next if !@battlers[idxBattler]
          next if idxBattler != local_slot && idxBattler != remote_slot
          next if @choices[idxBattler][0] != :None

          anil_wait_for_remote_command_phase_unlock(ctx) if idxBattler == local_slot

          if !pbCanShowCommands?(idxBattler)
            if idxBattler == remote_slot
              AnilLanRework.log("coop loop wait remote auto slot=#{remote_slot} battle_id=#{ctx.battle_id}")
              remote_actions = AnilLanRework::BattleSync.wait_for_remote_actions("Aguardando parceiro...")
              if remote_actions && remote_actions[0]
                action = remote_actions[0]
                AnilLanRework.log("coop loop recv remote auto action slot=#{remote_slot} kind=#{action['kind']} battle_id=#{ctx.battle_id}")
                AnilLanRework::BattleSync.apply_remote_action(self, remote_slot, action)
              else
                AnilLanRework.log("coop loop remote auto timeout slot=#{remote_slot} fallback battle_id=#{ctx.battle_id}")
                pbAutoChooseMove(remote_slot) rescue nil
              end
            else
              pbAutoChooseMove(idxBattler) rescue nil
              action = AnilLanRework::BattleSync.serialize_coop_choice(self, idxBattler)
              AnilLanRework.log("coop loop send local auto action slot=#{idxBattler} kind=#{action['kind']} battle_id=#{ctx.battle_id}")
              AnilLanRework::BattleSync.send_battle_action([action])
            end
            next
          end

          if idxBattler == remote_slot
            AnilLanRework.log("coop loop wait remote slot=#{remote_slot} battle_id=#{ctx.battle_id}")
            remote_actions = AnilLanRework::BattleSync.wait_for_remote_actions("Aguardando parceiro...")
            if remote_actions && remote_actions[0]
              action = remote_actions[0]
              AnilLanRework.log("coop loop recv remote action slot=#{remote_slot} kind=#{action['kind']} battle_id=#{ctx.battle_id}")
              AnilLanRework::BattleSync.apply_remote_action(self, remote_slot, action)
            else
              AnilLanRework.log("coop loop remote timeout slot=#{remote_slot} fallback battle_id=#{ctx.battle_id}")
              pbAutoChooseMove(remote_slot) rescue nil
            end
            next
          end

          actioned.push(idxBattler)
          commandsEnd = false
          loop do
            cmd = pbCommandMenu(idxBattler, actioned.length == 1)
            if cmd > 0 && @battlers[idxBattler].effects[PBEffects::SkyDrop] >= 0
              pbDisplay(_INTL("¡Caída Libre no deja cambiar a #{@battlers[idxBattler].pbThis(true)}!"))
              next
            end
            case cmd
            when 0
              break if pbFightMenu(idxBattler)
            when 1
              break if pbItemMenu(idxBattler, actioned.length == 1)
            when 2
              break if pbPartyMenu(idxBattler)
            when 3
              if pbRunMenu(idxBattler)
                commandsEnd = true
                break
              end
            when 4
              break if pbCallMenu(idxBattler)
            when -2
              pbDebugMenu
              next
            when -1
              next if actioned.length <= 1
              actioned.pop
              idxBattler = actioned.last - 1
              pbCancelChoice(idxBattler + 1)
              actioned.pop
              break
            end
            pbCancelChoice(idxBattler)
          end

          if @choices[idxBattler] && @choices[idxBattler][0] != :None
            action = AnilLanRework::BattleSync.serialize_coop_choice(self, idxBattler)
            AnilLanRework.log("coop loop send local action slot=#{idxBattler} kind=#{action['kind']} battle_id=#{ctx.battle_id}")
            AnilLanRework::BattleSync.send_battle_action([action])
          end
          break if commandsEnd
        end
        return
      end
      anil_rework_original_pbCommandPhaseLoop(isPlayer, *args)
    end

    def pbCommandMenu(idxBattler, firstAction)
      anil_rework_original_pbCommandMenu(idxBattler, firstAction)
    end

    def pbFightMenu(idxBattler)
      anil_rework_original_pbFightMenu(idxBattler)
    end

    def pbSetUpSides(*args)
      ctx = AnilLanRework::BattleSync.active_context
      AnilLanRework.log("battle setup sides start battle_id=#{ctx&.battle_id} mode=#{ctx&.mode} size=#{@sideSizes.inspect} players=#{Array(@player).length} opponents=#{Array(@opponent).length}")
      result = anil_rework_original_pbSetUpSides(*args)
      battlers = @battlers.compact.map { |b| "#{b.index}:#{b.name}" }.join(", ")
      AnilLanRework.log("battle setup sides done battle_id=#{ctx&.battle_id} sendOuts=#{result.inspect} battlers=[#{battlers}]")
      result
    end

    def pbStartBattleSendOut(sendOuts, *args)
      ctx = AnilLanRework::BattleSync.active_context
      AnilLanRework.log("battle sendout start battle_id=#{ctx&.battle_id} sendOuts=#{sendOuts.inspect}")
      result = anil_rework_original_pbStartBattleSendOut(sendOuts, *args)
      AnilLanRework.log("battle sendout done battle_id=#{ctx&.battle_id}")
      result
    end

    def pbBattleLoop(*args)
      ctx = AnilLanRework::BattleSync.active_context
      AnilLanRework.log("battle loop enter battle_id=#{ctx&.battle_id}")
      anil_rework_original_pbBattleLoop(*args)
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
      result = anil_phase_probe_original_pbCommandPhase(*args)
      anil_phase_probe_log("pvp phase exit pbCommandPhase", "battlers=#{anil_phase_probe_battlers}") if anil_phase_probe_pvp?
      result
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
      result = anil_phase_probe_original_pbSwitchInBetween(idxBattler, checkLaxOnly, canCancel)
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

if defined?(Battle)
  class Battle
    if method_defined?(:pbAttackPhase)
      alias anil_rework_original_pbAttackPhase pbAttackPhase unless method_defined?(:anil_rework_original_pbAttackPhase)

      def pbAttackPhase(*args)
        ctx = AnilLanRework::BattleSync.active_context rescue nil
        if ctx && ctx.mode == :pvp && AnilLanRework.connected?
          unless instance_variable_get(:@anil_rework_pvp_turn_synced)
            # Fail-safe: ensure turn bundles are exchanged before ANY move is processed.
            AnilLanRework.log("pvp: fail-safe turn sync (attack_phase_start) battle_id=#{ctx.battle_id}")
            AnilLanRework::BattleSync.sync_pvp_turn_bundle(self, "attack_phase_fallback")
            instance_variable_set(:@anil_rework_pvp_turn_synced, true)
          end
        end
        result = anil_rework_original_pbAttackPhase(*args)
        if ctx && ctx.mode == :pvp && AnilLanRework.connected?
          AnilLanRework::BattleSync.verify_pvp_turn_hash!(self)
        elsif ctx && ctx.client_index.to_i == 0
          AnilLanRework::BattleSync.send_battle_status_snapshot(self)
        end
        result
      end
    end

    if method_defined?(:pbEntryHazards)
      alias anil_rework_original_pbEntryHazards pbEntryHazards unless method_defined?(:anil_rework_original_pbEntryHazards)

      def pbEntryHazards(battler)
        result = anil_rework_original_pbEntryHazards(battler)
        ctx = AnilLanRework::BattleSync.active_context rescue nil
        if ctx && ctx.mode == :coop && ctx.client_index.to_i == 0 && AnilLanRework.connected?
          # Hazards alter side/battler state without always generating an HP event.
          AnilLanRework::BattleSync.send_battle_status_snapshot(self)
        end
        result
      end
    end

    if method_defined?(:pbEndOfRoundPhase)
      alias anil_rework_original_pbEndOfRoundPhase pbEndOfRoundPhase unless method_defined?(:anil_rework_original_pbEndOfRoundPhase)

      def pbEndOfRoundPhase(*args)
        result = anil_rework_original_pbEndOfRoundPhase(*args)
        ctx = AnilLanRework::BattleSync.active_context rescue nil
        if ctx && ctx.mode == :coop && ctx.client_index.to_i == 0 && AnilLanRework.connected?
          # Keep counters such as Toxic/Trapping/ProtectRate and side/field effects aligned.
          AnilLanRework::BattleSync.send_battle_status_snapshot(self)
        end
        result
      end
    end
  end
end

module Input
  class << self
    alias anil_rework_turbo_lock_update update unless method_defined?(:anil_rework_turbo_lock_update)
  end

  def self.update
    ctx = AnilLanRework::BattleSync.active_context rescue nil
    if ctx && [:pvp, :coop].include?(ctx.mode) && AnilLanRework.connected?
      $GameSpeed = 0 if defined?($GameSpeed) && $GameSpeed.to_i != 0
      if defined?($CanToggle)
        old_can_toggle = $CanToggle
        $CanToggle = false
        anil_rework_turbo_lock_update
        $CanToggle = old_can_toggle
        return
      end
    end
    anil_rework_turbo_lock_update
  end
end

if defined?(Battle) && defined?(Battle::Move::UseRandomMove)
  class Battle::Move::UseRandomMove
    alias anil_rework_original_use_random_move_pbMoveFailed? pbMoveFailed? unless method_defined?(:anil_rework_original_use_random_move_pbMoveFailed?)
    alias anil_rework_original_use_random_move_pbEffectGeneral pbEffectGeneral unless method_defined?(:anil_rework_original_use_random_move_pbEffectGeneral)

    def pbMoveFailed?(user, targets)
      battle = @battle rescue nil
      ctx = AnilLanRework::BattleSync.active_context rescue nil
      @anil_rework_synced_target = nil
      if !ctx || !battle || ![:pvp, :coop].include?(ctx.mode) || !AnilLanRework.connected?
        return anil_rework_original_use_random_move_pbMoveFailed?(user, targets)
      end

      idx_battler = user.index.to_i rescue -1
      if AnilLanRework::BattleSync.local_battler_for_called_move?(battle, idx_battler)
        failed = anil_rework_original_use_random_move_pbMoveFailed?(user, targets)
        if !failed && @metronomeMove
          synced_target = AnilLanRework::BattleSync.serialize_called_move_target(battle, idx_battler, @metronomeMove)
          # Use the same resolved target locally that will be sent to the peer.
          @anil_rework_synced_target = AnilLanRework::BattleSync.resolve_remote_target(battle, idx_battler, synced_target)
          AnilLanRework.log("metronome resolved locally battle_id=#{ctx.battle_id} battler=#{idx_battler} move=#{@metronomeMove}")
          AnilLanRework::BattleSync.send_called_move_resolution(battle, idx_battler, @metronomeMove, synced_target)
        end
        return failed
      end

      packet = AnilLanRework::BattleSync.wait_for_remote_called_move(idx_battler)
      if packet && packet["resolved_move"]
        @metronomeMove = packet["resolved_move"].to_sym rescue packet["resolved_move"]
        local_rng_before = ctx.rng.snapshot if ctx.rng
        ctx.rng.restore(packet["rng"]) if packet["rng"].is_a?(Hash) && ctx.rng
        local_rng_after = ctx.rng.snapshot if ctx.rng
        @anil_rework_synced_target = AnilLanRework::BattleSync.resolve_remote_target(battle, idx_battler, packet["resolved_target"])
        AnilLanRework.log("metronome resolved remotely battle_id=#{ctx.battle_id} battler=#{idx_battler} remote_battler=#{packet['remote_battler']} move=#{@metronomeMove} target=#{@anil_rework_synced_target.inspect} local_rng_before=#{local_rng_before.inspect} packet_rng=#{packet['rng'].inspect} local_rng_after=#{local_rng_after.inspect}")
        return false
      end

      AnilLanRework.log("metronome sync timeout battle_id=#{ctx.battle_id} battler=#{idx_battler}")
      anil_rework_original_use_random_move_pbMoveFailed?(user, targets)
    end

    def pbEffectGeneral(user)
      target = @anil_rework_synced_target
      @anil_rework_synced_target = nil
      return anil_rework_original_use_random_move_pbEffectGeneral(user) if target.nil?
      battle = user.instance_variable_get(:@battle) rescue nil
      ctx = AnilLanRework::BattleSync.active_context rescue nil
      target_battler = battle.battlers[target] rescue nil
      if ctx && ctx.mode == :pvp && battle
        trace = {
          "source" => "metronome",
          "user"   => user.index.to_i,
          "target" => target.to_i,
          "move"   => @metronomeMove.to_s
        }
        battle.instance_variable_set(:@anil_rework_debug_move_trace, trace)
        user_before = "#{user.hp.to_i}/#{user.totalhp.to_i} status=#{(user.status || :NONE).to_s}"
        target_before = if target_battler
          "#{target_battler.hp.to_i}/#{target_battler.totalhp.to_i} status=#{(target_battler.status || :NONE).to_s}"
        else
          "nil"
        end
        AnilLanRework.log("pvp metronome execute start battle_id=#{ctx.battle_id} user=#{user.index}:#{(user.pokemon&.name || user.name rescue '?')} move=#{@metronomeMove} target=#{target}:#{(target_battler&.pokemon&.name || target_battler&.name rescue '?')} user_before=#{user_before} target_before=#{target_before}")
      end
      begin
        result = user.pbUseMoveSimple(@metronomeMove, target)
        if ctx && ctx.mode == :pvp && battle
          user_after = "#{user.hp.to_i}/#{user.totalhp.to_i} status=#{(user.status || :NONE).to_s}"
          target_after = if target_battler
            "#{target_battler.hp.to_i}/#{target_battler.totalhp.to_i} status=#{(target_battler.status || :NONE).to_s}"
          else
            "nil"
          end
          AnilLanRework.log("pvp metronome execute end battle_id=#{ctx.battle_id} user=#{user.index}:#{(user.pokemon&.name || user.name rescue '?')} move=#{@metronomeMove} target=#{target}:#{(target_battler&.pokemon&.name || target_battler&.name rescue '?')} user_after=#{user_after} target_after=#{target_after}")
        end
        result
      ensure
        battle.instance_variable_set(:@anil_rework_debug_move_trace, nil) if ctx && ctx.mode == :pvp && battle
      end
    end
  end
end

if defined?(Battle) && defined?(Battle::Battler)
  class Battle::Battler
    alias anil_rework_original_battler_pbReduceHP pbReduceHP unless method_defined?(:anil_rework_original_battler_pbReduceHP)
    alias anil_rework_original_battler_pbRecoverHP pbRecoverHP unless method_defined?(:anil_rework_original_battler_pbRecoverHP)

    def anil_rework_debug_battler_name
      (pokemon&.name || name rescue "?").to_s
    end

    def anil_rework_debug_pvp_hp_log(kind, amount, old_hp, new_hp)
      ctx = AnilLanRework::BattleSync.active_context rescue nil
      return unless ctx && ctx.mode == :pvp
      battle = instance_variable_get(:@battle) rescue nil
      trace = battle.instance_variable_get(:@anil_rework_debug_move_trace) if battle
      status = (self.status || :NONE).to_s rescue "NONE"
      trace_text = if trace.is_a?(Hash)
        " trace_source=#{trace['source']} trace_user=#{trace['user']} trace_target=#{trace['target']} trace_move=#{trace['move']}"
      else
        ""
      end
      AnilLanRework.log("pvp hp #{kind} battle_id=#{ctx.battle_id} battler=#{index}:#{anil_rework_debug_battler_name} old=#{old_hp} new=#{new_hp} delta=#{amount} status=#{status}#{trace_text}")
    rescue => e
      AnilLanRework.log("pvp hp #{kind} log error #{e.class}: #{e.message}")
    end

    def pbReduceHP(*args, **kwargs, &block)
      ctx = AnilLanRework::BattleSync.active_context rescue nil
      if ctx && ctx.mode == :pvp
        amount = args[0].to_i
        old_hp = self.hp.to_i
        result = anil_rework_original_battler_pbReduceHP(*args, **kwargs, &block)
        new_hp = self.hp.to_i
        anil_rework_debug_pvp_hp_log("damage", amount, old_hp, new_hp) if amount > 0 && new_hp != old_hp
        return result
      end
      return anil_rework_original_battler_pbReduceHP(*args, **kwargs, &block) unless ctx && ctx.mode == :coop

      amount = args[0].to_i
      return anil_rework_original_battler_pbReduceHP(*args, **kwargs, &block) if amount <= 0

      if ctx.client_index.to_i == 0
        old_hp = self.hp.to_i
        new_hp = [old_hp - amount, 0].max
        AnilLanRework::BattleSync.send_coop_hp_event(
          "battler" => self.index.to_i,
          "battler_ref" => AnilLanRework::BattleSync.serialize_coop_battler_reference(ctx.battle, self.index),
          "hp_kind" => "damage",
          "old_hp"  => old_hp,
          "new_hp"  => new_hp,
          "delta"   => amount,
          "rng"     => ctx.rng.snapshot
        )
        return anil_rework_original_battler_pbReduceHP(*args, **kwargs, &block)
      end

      packet = AnilLanRework::BattleSync.wait_for_remote_hp_event(self.index, "damage")
      if packet == :authoritative_none
        AnilLanRework.log("coop mirrored damage skipped battle_id=#{ctx.battle_id} battler=#{self.index} local=#{amount}")
        return 0
      end

      if packet
        ctx.rng.restore(packet["rng"]) if packet["rng"].is_a?(Hash)
        old_hp = packet["old_hp"].to_i
        delta = packet["delta"].to_i
        new_hp = packet["new_hp"].to_i
        self.hp = old_hp rescue self.instance_variable_set(:@hp, old_hp)
        args[0] = delta
        result = anil_rework_original_battler_pbReduceHP(*args, **kwargs, &block)
        self.hp = new_hp rescue self.instance_variable_set(:@hp, new_hp)
        AnilLanRework.log("coop mirrored damage battle_id=#{ctx.battle_id} battler=#{self.index} old=#{old_hp} new=#{new_hp} delta=#{delta}")
        return result
      end

      AnilLanRework.log("coop hp damage timeout battle_id=#{ctx.battle_id} battler=#{self.index} local=#{amount}")
      anil_rework_original_battler_pbReduceHP(*args, **kwargs, &block)
    end

    def pbRecoverHP(*args, **kwargs, &block)
      ctx = AnilLanRework::BattleSync.active_context rescue nil
      if ctx && ctx.mode == :pvp
        amount = args[0].to_i
        old_hp = self.hp.to_i
        result = anil_rework_original_battler_pbRecoverHP(*args, **kwargs, &block)
        new_hp = self.hp.to_i
        anil_rework_debug_pvp_hp_log("heal", amount, old_hp, new_hp) if amount > 0 && new_hp != old_hp
        return result
      end
      return anil_rework_original_battler_pbRecoverHP(*args, **kwargs, &block) unless ctx && ctx.mode == :coop

      amount = args[0].to_i
      return anil_rework_original_battler_pbRecoverHP(*args, **kwargs, &block) if amount <= 0

      if ctx.client_index.to_i == 0
        old_hp = self.hp.to_i
        max_hp = self.totalhp.to_i rescue old_hp + amount
        new_hp = [old_hp + amount, max_hp].min
        AnilLanRework::BattleSync.send_coop_hp_event(
          "battler" => self.index.to_i,
          "battler_ref" => AnilLanRework::BattleSync.serialize_coop_battler_reference(ctx.battle, self.index),
          "hp_kind" => "heal",
          "old_hp"  => old_hp,
          "new_hp"  => new_hp,
          "delta"   => amount,
          "rng"     => ctx.rng.snapshot
        )
        return anil_rework_original_battler_pbRecoverHP(*args, **kwargs, &block)
      end

      packet = AnilLanRework::BattleSync.wait_for_remote_hp_event(self.index, "heal")
      if packet == :authoritative_none
        AnilLanRework.log("coop mirrored heal skipped battle_id=#{ctx.battle_id} battler=#{self.index} local=#{amount}")
        return 0
      end

      if packet
        ctx.rng.restore(packet["rng"]) if packet["rng"].is_a?(Hash)
        old_hp = packet["old_hp"].to_i
        delta = packet["delta"].to_i
        new_hp = packet["new_hp"].to_i
        self.hp = old_hp rescue self.instance_variable_set(:@hp, old_hp)
        args[0] = delta
        result = anil_rework_original_battler_pbRecoverHP(*args, **kwargs, &block)
        self.hp = new_hp rescue self.instance_variable_set(:@hp, new_hp)
        AnilLanRework.log("coop mirrored heal battle_id=#{ctx.battle_id} battler=#{self.index} old=#{old_hp} new=#{new_hp} delta=#{delta}")
        return result
      end

      AnilLanRework.log("coop hp heal timeout battle_id=#{ctx.battle_id} battler=#{self.index} local=#{amount}")
      anil_rework_original_battler_pbRecoverHP(*args, **kwargs, &block)
    end
  end
end

class Spriteset_Map
  alias anil_rework_initialize initialize unless method_defined?(:anil_rework_initialize)
  alias anil_rework_update update unless method_defined?(:anil_rework_update)
  alias anil_rework_dispose dispose unless method_defined?(:anil_rework_dispose)

  def initialize(*args)
    @anil_rework_remote_sprites = {}
    @anil_rework_remote_followers = {}
    @anil_rework_peer_busy_effects = {}
    @anil_rework_peer_busy_snapshot = {}
    @anil_rework_peer_map_snapshot = {}
    @anil_rework_peer_visibility_snapshot = {}
    anil_rework_initialize(*args)
  end

  def update
    anil_rework_update
    return unless AnilLanRework.enabled? && AnilLanRework.connected? && $game_map
    return unless @map == $game_map

    viewport = Spriteset_Map.viewport rescue nil
    return unless viewport

    current_map_id = $game_map.map_id
    AnilLanRework.players.each do |peer_id, peer|
      # Garante que não recrie o próprio jogador
      next if peer_id.to_s == AnilLanRework.self_internal_id.to_s
      
      peer_map_id = peer.map_id
      on_this_map = peer_map_id == current_map_id && !AnilLanRework::WorldSync.hide_peer_sprite?(peer)
      visibility_snapshot = "#{peer_map_id}|#{current_map_id}|#{on_this_map ? 1 : 0}|#{peer.char_name}"
      if @anil_rework_peer_visibility_snapshot[peer_id] != visibility_snapshot
        @anil_rework_peer_visibility_snapshot[peer_id] = visibility_snapshot
        AnilLanRework.log("peer visibility peer=#{peer_id} peer_map=#{peer_map_id} current_map=#{current_map_id} visible=#{on_this_map} char=#{peer.char_name}")
      end
      unless on_this_map
        if @anil_rework_remote_sprites[peer_id]
          @anil_rework_remote_sprites[peer_id].dispose rescue nil
          @anil_rework_remote_sprites.delete(peer_id)
          @anil_rework_peer_busy_effects[peer_id]&.dispose rescue nil
          @anil_rework_peer_busy_effects.delete(peer_id)
          @anil_rework_peer_busy_snapshot.delete(peer_id)
          @anil_rework_peer_map_snapshot.delete(peer_id)
        end
        if @anil_rework_remote_followers[peer_id]
          @anil_rework_remote_followers[peer_id][0].dispose rescue nil
          @anil_rework_remote_followers.delete(peer_id)
        end
        next
      end
      busy_state = peer.occupied_reason
      previous_busy_state = @anil_rework_peer_busy_snapshot.fetch(peer_id, :__unknown__)
      if previous_busy_state != busy_state
        @anil_rework_peer_busy_snapshot[peer_id] = busy_state
      end
      busy_effect = @anil_rework_peer_busy_effects[peer_id]
      if busy_state.nil?
        busy_effect&.dispose rescue nil
        @anil_rework_peer_busy_effects.delete(peer_id)
      elsif busy_effect
        busy_effect.dispose rescue nil
        @anil_rework_peer_busy_effects.delete(peer_id)
      end
      peer.update_anim

      unless @anil_rework_remote_sprites[peer_id]
        @anil_rework_remote_sprites[peer_id] = Sprite_Character.new(viewport, peer)
        @anil_rework_peer_map_snapshot[peer_id] = peer_map_id
        AnilLanRework.log("remote sprite created peer=#{peer_id} map=#{peer_map_id} x=#{peer.x} y=#{peer.y} char=#{peer.char_name}")
      end
      @anil_rework_remote_sprites[peer_id].update rescue nil

      follower_name = peer.follower_char.to_s
      # Verifica se o nome do follower é válido e não é um tile ID (que causaria o bug da árvore)
      if follower_name.empty? || follower_name.to_i > 0
        if @anil_rework_remote_followers[peer_id]
          @anil_rework_remote_followers[peer_id][0].dispose rescue nil
          @anil_rework_remote_followers.delete(peer_id)
        end
        next
      end

      unless @anil_rework_remote_followers[peer_id]
        fake = AnilLanRework::RemotePeer.new
        follower_sprite = Sprite_Character.new(viewport, fake) rescue nil
        @anil_rework_remote_followers[peer_id] = [follower_sprite, fake] if follower_sprite
      end
      next unless @anil_rework_remote_followers[peer_id]

      fake = @anil_rework_remote_followers[peer_id][1]
      fake.character_name = follower_name
      fake.direction = peer.direction
      fake.pattern = peer.pattern
      fake.map_id = peer_map_id
      fake.status_id = peer.status_id
      fake.remote_follower_visual = true
      fake.calculate_bush_depth rescue nil
      ox = (peer.direction == 6 ? -1 : peer.direction == 4 ? 1 : 0)
      oy = (peer.direction == 2 ? -1 : peer.direction == 8 ? 1 : 0)
      fake.real_x = peer.real_x + (ox * peer.trx)
      fake.real_y = peer.real_y + (oy * peer.try)
      fake.x = peer.x + ox
      fake.y = peer.y + oy
      @anil_rework_remote_followers[peer_id][0].update rescue nil
    end

    stale_ids = (@anil_rework_remote_sprites.keys + @anil_rework_remote_followers.keys).uniq
    stale_ids.each do |peer_id|
      peer = AnilLanRework.players[peer_id]
      keep = peer && peer.map_id == current_map_id && !AnilLanRework::WorldSync.hide_peer_sprite?(peer)
      next if keep
      @anil_rework_remote_sprites[peer_id]&.dispose rescue nil
      @anil_rework_remote_sprites.delete(peer_id)
      @anil_rework_peer_busy_effects[peer_id]&.dispose rescue nil
      @anil_rework_peer_busy_effects.delete(peer_id)
      @anil_rework_peer_busy_snapshot.delete(peer_id)
      @anil_rework_peer_map_snapshot.delete(peer_id)
      @anil_rework_peer_visibility_snapshot.delete(peer_id)
      @anil_rework_remote_followers[peer_id]&.first&.dispose rescue nil
      @anil_rework_remote_followers.delete(peer_id)
    end
  end

  def dispose
    @anil_rework_remote_sprites&.each_value { |sprite| sprite.dispose rescue nil }
    @anil_rework_remote_followers&.each_value { |pair| pair[0].dispose rescue nil }
    @anil_rework_peer_busy_effects&.each_value { |sprite| sprite.dispose rescue nil }
    @anil_rework_peer_busy_effects&.clear
    @anil_rework_peer_busy_snapshot&.clear
    @anil_rework_peer_map_snapshot&.clear
    anil_rework_dispose
  end
end

if defined?(Sprite_Character)
  class Sprite_Character
    alias anil_rework_remote_follower_status_update update unless method_defined?(:anil_rework_remote_follower_status_update)

    def update
      anil_rework_remote_follower_status_update
      return unless @character.is_a?(AnilLanRework::RemotePeer)
      return unless @character.remote_follower_visual
      desired_tone = AnilLanRework::REMOTE_STATUS_TONES[@character.status_id] || Tone.new(0, 0, 0, 0)
      current_tone = self.tone rescue nil
      return if current_tone &&
                current_tone.red == desired_tone.red &&
                current_tone.green == desired_tone.green &&
                current_tone.blue == desired_tone.blue &&
                current_tone.gray == desired_tone.gray
      self.tone = desired_tone rescue nil
    rescue
    end
  end
end

class Game_Event
  alias anil_rework_update update unless method_defined?(:anil_rework_update)
  alias anil_rework_update_command update_command unless method_defined?(:anil_rework_update_command)
  alias anil_rework_check_event_trigger_auto check_event_trigger_auto unless method_defined?(:anil_rework_check_event_trigger_auto)
  if method_defined?(:check_event_trigger_touch) && !method_defined?(:anil_rework_check_event_trigger_touch)
    alias anil_rework_check_event_trigger_touch check_event_trigger_touch
  end

  def update
    anil_rework_update
    if AnilLanRework.enabled? && AnilLanRework::WorldSync.authoritative_for?(@map_id)
      AnilLanRework::WorldSync.interpolate_event!(self)
    end
  end

  def update_command
    if AnilLanRework.enabled? && AnilLanRework::WorldSync.authoritative_for?(@map_id) &&
       !AnilLanRework::WorldSync.remote_poke_event?(self)
      if $game_map && $game_map.need_refresh
        refresh rescue nil
      end
      @wait_count = 0
      @stop_count = 0
      return
    end
    anil_rework_update_command
  end

  def check_event_trigger_auto
    return if AnilLanRework.enabled? && AnilLanRework::WorldSync.authoritative_for?(@map_id) &&
              !AnilLanRework::WorldSync.remote_poke_event?(self)
    anil_rework_check_event_trigger_auto
  end

  def check_event_trigger_touch(*args)
    if AnilLanRework.enabled? && AnilLanRework::WorldSync.authoritative_for?(@map_id) &&
       !AnilLanRework::WorldSync.remote_poke_event?(self)
      return false
    end
    return anil_rework_check_event_trigger_touch(*args) if respond_to?(:anil_rework_check_event_trigger_touch, true)
    false
  end
end

class Game_Player
  alias anil_rework_update_command_new update_command_new unless method_defined?(:anil_rework_update_command_new)
  alias anil_rework_update_event_triggering update_event_triggering unless method_defined?(:anil_rework_update_event_triggering)

  def update_command_new
    return if AnilLanRework.enabled? && AnilLanRework::WorldSync.input_locked?
    anil_rework_update_command_new
  end

  def update_event_triggering
    return if AnilLanRework.enabled? && AnilLanRework::WorldSync.input_locked?
    anil_rework_update_event_triggering
  end
end

class Scene_Map
  attr_reader :spritesets if !method_defined?(:spritesets)
  alias anil_rework_scene_update update unless method_defined?(:anil_rework_scene_update)
  alias anil_rework_scene_main main unless method_defined?(:anil_rework_scene_main)
  alias anil_rework_transfer_player transfer_player unless method_defined?(:anil_rework_transfer_player)

  def main
    AnilLanRework.init_popups(nil)
    anil_rework_scene_main
    AnilLanRework.dispose_popups
  end

  def transfer_player(*args)
    result = anil_rework_transfer_player(*args)
    AnilLanRework.request_map_graphics_refresh!("map_transfer", 2)
    result
  end

  def update
    AnilLanRework.update_popups
    if !($game_temp&.message_window_showing) && !(pbMapInterpreterRunning? rescue false) &&
       !($game_temp && ($game_temp.in_menu rescue false))
      if (Input.trigger?(Input::F7) rescue false)
        pbPlayDecisionSE
        $game_player.straighten rescue nil
        Scene_Map_MultiplayerMainMenu.open
        return
      elsif (Input.trigger?(Input::F5) rescue false)
        pbPlayDecisionSE
        $game_player.straighten rescue nil
        AnilLanRework.hard_refresh_screen!("manual_f5_hard_refresh", 5)
        return
      end
    end

    anil_rework_scene_update

    if AnilLanRework.enabled? && AnilLanRework.connected?
      begin
        AnilLanRework::Router.tick
      rescue => e
        AnilLanRework.log("scene map network tick error #{e.class}: #{e.message}")
      end
    end

    AnilLanRework::MailboxSync.update
    AnilLanRework::PlayerMarket.update_pending unless AnilLanRework.enabled? && AnilLanRework.connected?
    if AnilLanRework.apply_pending_return_location!(self)
      return
    end
    if AnilLanRework.apply_pending_same_map_transfer!(self)
      return
    end

    AnilLanRework.process_delayed_map_refresh!(self)
    if AnilLanRework.consume_map_graphics_refresh?
      AnilLanRework.refresh_scene_map_graphics!(self)
      return
    end

    return unless AnilLanRework.enabled? && AnilLanRework.connected?

    AnilLanRework::BattleSync.update_pending_coop_invite
    AnilLanRework::BattleSync.update_pending_coop_start
    AnilLanRework::BattleSync.update_pending_invite
    AnilLanRework::BattleSync.update_pending_start
    AnilLanRework::TradeSync.update_pending
    AnilLanRework::ItemSync.update_pending
    AnilLanRework::PlayerMarket.update_pending
    return if AnilLanRework::WorldSync.input_locked?

    return if $game_temp&.message_window_showing
    return if (pbMapInterpreterRunning? rescue false)
    return unless $game_player

    if (Input.trigger?(Input::C) rescue false) ||
       (Input.trigger?(Input::T) rescue false)
      return if AnilLanRework.peer_interaction_suppressed?
      dir = $game_player.direction
      facing_x = $game_player.x + (dir == 6 ? 1 : dir == 4 ? -1 : 0)
      facing_y = $game_player.y + (dir == 2 ? 1 : dir == 8 ? -1 : 0)
      AnilLanRework.players.each_value do |peer|
        next unless peer.map_id == $game_map.map_id && peer.x == facing_x && peer.y == facing_y
        next if AnilLanRework::WorldSync.hide_peer_sprite?(peer)
        AnilLanRework.clear_input_buffer
        interaction_commands = [_INTL("Ver Pokemon"), _INTL("Trocar Pokemon"), _INTL("Enviar Item"), _INTL("Batalhar"), _INTL("Cancelar")]
        command = pbMessage(_INTL("O que desejas fazer?"), interaction_commands, interaction_commands.length)
        AnilLanRework.suppress_peer_interaction!
        AnilLanRework.clear_input_buffer
        case command
        when 0 then AnilLanRework::PlayerMarket.open_peer_follower_summary(peer)
        when 1 then AnilLanRework::TradeSync.request_trade(peer)
        when 2 then AnilLanRework::ItemSync.open_bag_for_peer(peer)
        when 3
          AnilLanRework::BattleSync.request_custom_duel(peer)
        end
        AnilLanRework.suppress_peer_interaction!(16)
        AnilLanRework.clear_input_buffer
        break
      end
    end
  end
end

MenuHandlers.add(:pc_menu, :anil_online_market_buy, {
  "name"  => proc { next _INTL("Loja de Jogadores") },
  "order" => 15,
  "effect" => proc { |_menu|
    if !AnilLanRework.enabled? || !AnilLanRework.connected?
      pbMessage(_INTL("Liga-te a uma sessao online para usar o mercado."))
    else
      AnilLanRework::PlayerMarket.open_pc_buy_menu
    end
    next false
  }
})

if defined?(PokemonStorageScreen)
  class PokemonStorageScreen
    alias anil_market_organise_commands organise_commands unless method_defined?(:anil_market_organise_commands)

    def organise_commands(selected, pokemon)
      commands = []
      cmdMove       = -1
      cmdSummary    = -1
      cmdWithdraw   = -1
      cmdItem       = -1
      cmdMark       = -1
      cmdPokedex    = -1
      cmdRelease    = -1
      cmdSellOnline = -1
      cmdDebug      = -1
      heldpoke = pbHeldPokemon
      if heldpoke
        helptext = _INTL("Selecionaste {1}.", heldpoke.name)
        commands[cmdMove = commands.length] = (pokemon) ? _INTL("Trocar") : _INTL("Colocar")
      elsif pokemon
        helptext = _INTL("Selecionaste {1}.", pokemon.name)
        commands[cmdMove = commands.length] = _INTL("Mover")
      elsif @heldpkmn
        helptext = _INTL("Selecionaste {1}.", @heldpkmn.name)
      else
        helptext = _INTL("Nenhum Pokemon selecionado.")
      end
      commands[cmdSummary = commands.length]  = _INTL("Resumo")
      commands[cmdWithdraw = commands.length] = (selected[0] == -1) ? _INTL("Guardar") : _INTL("Retirar")
      commands[cmdItem = commands.length]     = _INTL("Objeto")
      commands[cmdMark = commands.length]     = _INTL("Marcas")
      commands[cmdPokedex = commands.length]  = _INTL("Pokédex")
      if pokemon && AnilLanRework.enabled? && AnilLanRework.connected?
        commands[cmdSellOnline = commands.length] = _INTL("Vender")
      end
      commands[cmdRelease = commands.length]  = _INTL("Liberar")
      commands[cmdDebug = commands.length]    = _INTL("Debug") if $DEBUG
      commands[commands.length]               = _INTL("Cancelar")
      command = pbShowCommands(helptext, commands)
      if cmdMove >= 0 && command == cmdMove
        if @heldpkmn
          (pokemon) ? pbSwap(selected) : pbPlace(selected)
        else
          pbHold(selected)
        end
      elsif cmdSummary >= 0 && command == cmdSummary
        pbSummary(selected, @heldpkmn)
      elsif cmdWithdraw >= 0 && command == cmdWithdraw
        (selected[0] == -1) ? pbStore(selected, @heldpkmn) : pbWithdraw(selected, @heldpkmn)
      elsif cmdItem >= 0 && command == cmdItem
        pbItem(selected, @heldpkmn)
      elsif cmdMark >= 0 && command == cmdMark
        pbMark(selected, @heldpkmn)
      elsif cmdPokedex >= 0 && command == cmdPokedex
        openPokedexOnPokemon(pokemon.species, pokemon.gender, pokemon.form) if pokemon
        openPokedexOnPokemon(@heldpkmn.species, @heldpkmn.gender, @heldpkmn.form) if !pokemon && @heldpkmn
      elsif cmdSellOnline >= 0 && command == cmdSellOnline
        AnilLanRework::PlayerMarket.sell_storage_selected(self, selected, pokemon)
      elsif cmdRelease >= 0 && command == cmdRelease
        pbRelease(selected, @heldpkmn)
      elsif cmdDebug >= 0 && command == cmdDebug
        pbPokemonDebug((@heldpkmn) ? @heldpkmn : pokemon, selected, heldpoke)
      end
    end
  end
end

if defined?(pbPokemonMart) && !defined?(anil_market_original_pbPokemonMart)
  alias anil_market_original_pbPokemonMart pbPokemonMart
  def pbPokemonMart(stock, speech = nil, cantsell = false)
    return anil_market_original_pbPokemonMart(stock, speech, cantsell) unless AnilLanRework.enabled? && AnilLanRework.connected?
    loop do
      shop_type = pbMessage(
        speech || _INTL("Bem-vindo! O que deseja fazer?"),
        [_INTL("Loja Normal"), _INTL("Loja de Jogadores"), _INTL("Sair")],
        3
      )
      case shop_type
      when 0
        normal_commands = [_INTL("Comprar")]
        normal_commands << _INTL("Vender") unless cantsell
        normal_commands << _INTL("Cancelar")
        normal_choice = pbMessage(_INTL("Loja Normal"), normal_commands, normal_commands.length)
        if normal_choice == 0
          scene = PokemonMart_Scene.new
          screen = PokemonMartScreen.new(scene, stock)
          screen.pbBuyScreen
        elsif !cantsell && normal_choice == 1
          scene = PokemonMart_Scene.new
          screen = PokemonMartScreen.new(scene, stock)
          screen.pbSellScreen
        end
      when 1
        player_choice = pbMessage(
          _INTL("Loja de Jogadores"),
          [_INTL("Comprar"), _INTL("Vender"), _INTL("Cancelar")],
          3
        )
        case player_choice
        when 0 then AnilLanRework::PlayerMarket.open_item_buy_menu
        when 1 then AnilLanRework::PlayerMarket.open_item_sell_menu
        end
      else
        pbMessage(_INTL("Volte sempre!"))
        break
      end
    end
  end
end

# Cursor naming variant for JoiPlay multiplayer rename.
# It avoids the automatic switch from uppercase to lowercase after the first
# character, which can glitch on some virtual gamepad setups.
class MultiplayerJoiPlayPlayerNameEntryScene < PokemonEntryScene2
  def pbDrawRawTextPositions(bitmap, textpos)
    textpos.each do |i|
      text = i[0] || ""
      textsize = bitmap.text_size(text)
      x = i[1]
      y = i[2]
      case i[3]
      when :right, true, 1
        x -= textsize.width
      when :center, 2
        x -= (textsize.width / 2)
      end
      mode = i[6]
      mode = :none if !i[5]
      case mode
      when :outline, true, 1
        pbDrawOutlineText(bitmap, x, y, textsize.width, textsize.height, text, i[4], i[5])
      when :none
        pbDrawPlainText(bitmap, x, y, textsize.width, textsize.height, text, i[4])
      else
        pbDrawShadowText(bitmap, x, y, textsize.width, textsize.height, text, i[4], i[5])
      end
    end
  end

  def pbStartScene(helptext, minlength, maxlength, initialText, subject = 0, pokemon = nil)
    @viewport = Viewport.new(0, 0, Graphics.width, Graphics.height)
    @viewport.z = 99999
    @helptext = helptext
    @helper = CharacterEntryHelper.new(initialText)
    @bitmaps = []
    @@Characters.length.times do |i|
      @bitmaps[i] = AnimatedBitmap.new(sprintf("Graphics/UI/Naming/overlay_tab_%d", i + 1))
      b = @bitmaps[i].bitmap.clone
      pbSetSystemFont(b)
      textPos = []
      COLUMNS.times do |y|
        ROWS.times do |x|
          pos = (y * ROWS) + x
          textPos.push([@@Characters[i][0][pos], 44 + (x * 32), 24 + (y * 38), :center,
                        Color.new(16, 24, 32), Color.new(160, 160, 160)])
        end
      end
      pbDrawRawTextPositions(b, textPos)
      @bitmaps[@@Characters.length + i] = b
    end
    underline_bitmap = Bitmap.new(24, 6)
    underline_bitmap.fill_rect(2, 2, 22, 4, Color.new(168, 184, 184))
    underline_bitmap.fill_rect(0, 0, 22, 4, Color.new(16, 24, 32))
    @bitmaps.push(underline_bitmap)
    @sprites = {}
    @sprites["bg"] = IconSprite.new(0, 0, @viewport)
    @sprites["bg"].setBitmap("Graphics/UI/Naming/bg")
    case subject
    when 1
      meta = GameData::PlayerMetadata.get($player.character_ID)
      if meta
        @sprites["shadow"] = IconSprite.new(0, 0, @viewport)
        @sprites["shadow"].setBitmap("Graphics/UI/Naming/icon_shadow")
        @sprites["shadow"].x = 66
        @sprites["shadow"].y = 64
        filename = pbGetPlayerCharset(meta.walk_charset, nil, true)
        @sprites["subject"] = TrainerWalkingCharSprite.new(filename, @viewport)
        charwidth = @sprites["subject"].bitmap.width
        charheight = @sprites["subject"].bitmap.height
        @sprites["subject"].x = 88 - (charwidth / 8)
        @sprites["subject"].y = 76 - (charheight / 4)
      end
    when 2
      if pokemon
        @sprites["shadow"] = IconSprite.new(0, 0, @viewport)
        @sprites["shadow"].setBitmap("Graphics/UI/Naming/icon_shadow")
        @sprites["shadow"].x = 66
        @sprites["shadow"].y = 64
        @sprites["subject"] = PokemonIconSprite.new(pokemon, @viewport)
        @sprites["subject"].setOffset(PictureOrigin::CENTER)
        @sprites["subject"].x = 88
        @sprites["subject"].y = 54
        @sprites["gender"] = BitmapSprite.new(32, 32, @viewport)
        @sprites["gender"].x = 430
        @sprites["gender"].y = 54
        @sprites["gender"].bitmap.clear
        pbSetSystemFont(@sprites["gender"].bitmap)
        textpos = []
        if pokemon.male?
          textpos.push([_INTL("♂"), 0, 6, :left, Color.new(0, 128, 248), Color.new(168, 184, 184)])
        elsif pokemon.female?
          textpos.push([_INTL("♀"), 0, 6, :left, Color.new(248, 24, 24), Color.new(168, 184, 184)])
        end
        pbDrawRawTextPositions(@sprites["gender"].bitmap, textpos)
      end
    when 3
      @sprites["shadow"] = IconSprite.new(0, 0, @viewport)
      @sprites["shadow"].setBitmap("Graphics/UI/Naming/icon_shadow")
      @sprites["shadow"].x = 66
      @sprites["shadow"].y = 64
      @sprites["subject"] = TrainerWalkingCharSprite.new(pokemon.to_s, @viewport)
      charwidth = @sprites["subject"].bitmap.width
      charheight = @sprites["subject"].bitmap.height
      @sprites["subject"].x = 88 - (charwidth / 8)
      @sprites["subject"].y = 76 - (charheight / 4)
    when 4
      @sprites["subject"] = TrainerWalkingCharSprite.new(nil, @viewport)
      @sprites["subject"].altcharset = "Graphics/UI/Naming/icon_storage"
      @sprites["subject"].anim_duration = 0.4
      charwidth = @sprites["subject"].bitmap.width
      charheight = @sprites["subject"].bitmap.height
      @sprites["subject"].x = 88 - (charwidth / 8)
      @sprites["subject"].y = 52 - (charheight / 2)
    end
    @sprites["bgoverlay"] = BitmapSprite.new(Graphics.width, Graphics.height, @viewport)
    pbDoUpdateOverlay
    @blanks = []
    @mode = 0
    @minlength = minlength
    @maxlength = maxlength
    @maxlength.times do |i|
      @sprites["blank#{i}"] = Sprite.new(@viewport)
      @sprites["blank#{i}"].x = 160 + (24 * i)
      @sprites["blank#{i}"].bitmap = @bitmaps[@bitmaps.length - 1]
      @blanks[i] = 0
    end
    @sprites["bottomtab"] = Sprite.new(@viewport)
    @sprites["bottomtab"].x = 22
    @sprites["bottomtab"].y = 162
    @sprites["bottomtab"].bitmap = @bitmaps[@@Characters.length]
    @sprites["toptab"] = Sprite.new(@viewport)
    @sprites["toptab"].x = 22 - 504
    @sprites["toptab"].y = 162
    @sprites["toptab"].bitmap = @bitmaps[@@Characters.length + 1]
    @sprites["controls"] = IconSprite.new(0, 0, @viewport)
    @sprites["controls"].x = 16
    @sprites["controls"].y = 96
    @sprites["controls"].setBitmap(_INTL("Graphics/UI/Naming/overlay_controls"))
    @sprites["overlay"] = BitmapSprite.new(Graphics.width, Graphics.height, @viewport)
    pbDoUpdateOverlay2
    @sprites["cursor"] = NameEntryCursor.new(@viewport)
    @cursorpos = 0
    @refreshOverlay = true
    @sprites["cursor"].setCursorPos(@cursorpos)
    pbFadeInAndShow(@sprites) { pbUpdate }
  end

  def pbDoUpdateOverlay
    return if !@refreshOverlay
    @refreshOverlay = false
    bgoverlay = @sprites["bgoverlay"].bitmap
    bgoverlay.clear
    pbSetSystemFont(bgoverlay)
    textPositions = [
      [@helptext, 160, 18, :left, Color.new(16, 24, 32), Color.new(168, 184, 184)]
    ]
    chars = @helper.textChars
    x = 172
    chars.each do |ch|
      textPositions.push([ch, x, 54, :center, Color.new(16, 24, 32), Color.new(168, 184, 184)])
      x += 24
    end
    pbDrawRawTextPositions(bgoverlay, textPositions)
  end

  def pbEntry
    ret = ""
    loop do
      Graphics.update
      Input.update
      pbUpdate
      next if pbMoveCursor
      if Input.trigger?(Input::SPECIAL)
        pbChangeTab
      elsif Input.trigger?(Input::ACTION)
        @cursorpos = OK
        @sprites["cursor"].setCursorPos(@cursorpos)
      elsif Input.trigger?(Input::BACK)
        @helper.delete
        pbPlayCancelSE
        pbUpdateOverlay
      elsif Input.trigger?(Input::USE)
        case @cursorpos
        when BACK
          @helper.delete
          pbPlayCancelSE
          pbUpdateOverlay
        when OK
          pbSEPlay("GUI naming confirm")
          if @helper.length >= @minlength
            ret = @helper.text
            break
          end
        when MODE1
          pbChangeTab(0) if @mode != 0
        when MODE2
          pbChangeTab(1) if @mode != 1
        when MODE3
          pbChangeTab(2) if @mode != 2
        when MODE4
          pbChangeTab(3) if @mode != 3
        else
          cursormod = @cursorpos % ROWS
          cursordiv = @cursorpos / ROWS
          charpos = (cursordiv * ROWS) + cursormod
          chset = @@Characters[@mode][0]
          @helper.delete if @helper.length >= @maxlength
          @helper.insert(chset[charpos])
          pbPlayCursorSE
          if @helper.length >= @maxlength
            @cursorpos = OK
            @sprites["cursor"].setCursorPos(@cursorpos)
          end
          pbUpdateOverlay
        end
      end
    end
    Input.update
    return ret
  end
end

#-------------------------------------------------------------------------------
# Scene_Map_MultiplayerMainMenu
# Menu principal: Abrir host / Entrar / Trocar personagem / Desconectar
# Fluxo: escolha -> carregar save se preciso -> abrir lobby com acao pre-selecionada
#-------------------------------------------------------------------------------
module Scene_Map_MultiplayerMainMenu
  module_function

  def open
    # Mostra o overlay apenas enquanto o menu estiver aberto
    overlay = AnilLanRework::Overlay.new(nil) rescue nil
    overlay&.update

    commands = []
    actions = []
    commands << _INTL("Multiplayer - Abrir")
    actions << :host
    commands << _INTL("Multiplayer - Entrar")
    actions << :join
    commands << _INTL("Digitar IP")
    actions << :join_manual
    commands << _INTL("Trocar Personagem")
    actions << :character
    unless AnilLanRework.connected?
      commands << _INTL("Mudar Nome")
      actions << :rename
    end
    commands << _INTL("Desconectar")
    actions << :disconnect
    commands << _INTL("Cancelar")
    actions << :cancel

    header = if AnilLanRework.connected?
      role = AnilLanRework.host? ? _INTL("Host") : _INTL("Cliente")
      AnilLanRework.ui_format("Multiplayer [{1} conectado]", role)
    else
      _INTL("Multiplayer [desconectado]")
    end

    choice = pbMessage(header, commands, commands.length)

    # Esconde e limpa o overlay quando o jogador escolhe uma opção
    overlay&.dispose rescue nil

    case actions[choice]
    when :host
      return unless ensure_save_loaded("abrir")
      open_lobby_with_action(:host)
    when :join
      return unless ensure_save_loaded("entrar")
      open_lobby_with_action(:join)
    when :join_manual
      return unless ensure_save_loaded("entrar")
      do_join_manual_on_map
    when :character
      open_lobby_with_action(:character)
    when :rename
      change_player_name
    when :disconnect
      do_disconnect_from_menu
    end
  end

  # Submenu de opcoes desativado temporariamente no F7.
  def option_state_label(enabled)
    enabled ? _INTL("On") : _INTL("Off")
  end

  # Submenu de opcoes desativado temporariamente no F7.
  def open_options_menu
    loop do
      commands = [
        _INTL("Coop Parcial {1}", option_state_label(AnilLanRework.coop_partial_enabled?)),
        _INTL("Coop Total {1}", option_state_label(AnilLanRework.coop_total_enabled?)),
        _INTL("Voltar")
      ]
      header = _INTL("Opcoes do Multiplayer")
      choice = pbMessage(header, commands, commands.length)
      case choice
      when 0
        enabled = !AnilLanRework.coop_partial_enabled?
        AnilLanRework.set_coop_partial_enabled(enabled)
        pbMessage(enabled ?
          _INTL("Coop Parcial ativado. O Coop Total foi desligado automaticamente.") :
          _INTL("Coop Parcial desativado.")
        )
      when 1
        enabled = !AnilLanRework.coop_total_enabled?
        AnilLanRework.set_coop_total_enabled(enabled)
        pbMessage(enabled ?
          _INTL("Coop Total ativado. O Coop Parcial foi desligado automaticamente.\nReconecte a sessao para aplicar totalmente a sincronizacao de mundo.") :
          _INTL("Coop Total desativado.")
        )
      else
        break
      end
    end
  end

  def change_player_name
    return unless ensure_save_loaded("mudar nome")
    current_name = $player.name.to_s
    new_name = prompt_player_name_for_multiplayer(current_name)
    new_name = new_name.to_s.strip
    return if new_name.empty?
    return if new_name == current_name
    $player.name = new_name
    AnilLanRework.self_name = new_name
    AnilLanRework.update_player_config
    if AnilLanRework.connected?
      pbMessage(_INTL("Nome alterado. Reconecte a sessao para que os outros jogadores vejam o novo nome."))
    else
      pbMessage(_INTL("Nome alterado com sucesso."))
    end
  rescue => e
    AnilLanRework.log("change_player_name error #{e.class}: #{e.message}")
    pbMessage(_INTL("Nao foi possivel alterar o nome agora."))
  end

  def prompt_player_name_for_multiplayer(current_name)
    help_text = _INTL("Novo nome do jogador?")
    return pbEnterPlayerName(help_text, 1, Settings::MAX_PLAYER_NAME_SIZE, current_name, true) unless $joiplay

    ret = ""
    pbFadeOutIn(99999, true) do
      scene = MultiplayerJoiPlayPlayerNameEntryScene.new
      screen = PokemonEntry.new(scene)
      ret = screen.pbStartScreen(help_text, 1, Settings::MAX_PLAYER_NAME_SIZE, current_name, 1, nil)
    end
    ret
  end

  def do_disconnect_from_menu
    if AnilLanRework.connected?
      return unless pbConfirmMessage(_INTL("Desconectar da sessao multiplayer atual?"))
      AnilLanRework.disconnect
      AnilLanRework.request_map_graphics_refresh!("menu_disconnect", 3)
      pbMessage(_INTL("Desconectado com sucesso."))
    else
      pbMessage(_INTL("Nao ha nenhuma sessao multiplayer ativa."))
    end
  end

  def open_lobby_with_action(action)
    case action
    when :character
      pbFadeOutIn do
        AnilLanRework.clear_input_buffer
        scene = Scene_CharacterSelect.new
        scene.main
        AnilLanRework.clear_input_buffer
      end
      return
    when :host
      do_host_on_map
    when :join
      do_join_on_map
    end
  end

  def do_host_on_map
    player_id = AnilLanRework.read_cfg(AnilLanRework::PLAYER_CFG, "id", AnilLanRework.machine_token).to_s
    player_id = AnilLanRework.machine_token if player_id.empty?
    player_name = ($player&.name || "Jogador").to_s
    player_char = ($player&.multiplayer_skin || $game_player&.character_name).to_s
    
    # -------------------------------------------------------------
    # SELEÇÃO DE IP PARA HOSPEDAR (Local ou ZeroTier)
    # -------------------------------------------------------------
    ips = AnilLanRework.local_ipv4_candidates
    ip_commands = ips.map { |ip| "#{ip} [#{AnilLanRework.detect_network_type(ip)}]" }
    ip_commands << _INTL("Todas as redes (0.0.0.0)")
    ip_commands << _INTL("Cancelar")

    choice = pbMessage(_INTL("Em qual rede deseja abrir o servidor?"), ip_commands, ip_commands.length)
    return if choice < 0 || choice == ip_commands.length - 1

    bind_ip = (choice == ip_commands.length - 2) ? "0.0.0.0" : ips[choice]
    connect_ip = (bind_ip == "0.0.0.0") ? "127.0.0.1" : bind_ip
    
    pbMessage(_INTL("Iniciando servidor em {1}...\\wt[30]\\^", bind_ip))
    
    server_ready = false
    thread = Thread.new do
      begin
        LanCableReworkServer.new(bind_ip).run
      rescue => e
        AnilLanRework.log("server thread error #{e.class}: #{e.message}")
      end
    end
    
    start_time = Time.now.to_f
    while Time.now.to_f - start_time < 2.0
      begin
        probe = TCPSocket.new(connect_ip, AnilLanRework::SERVER_PORT)
        probe.close
        server_ready = true
        break
      rescue
        sleep(0.1)
      end
    end
    
    unless server_ready
      pbMessage(_INTL("ERRO: O servidor local nao pode ser iniciado no IP {1}.", bind_ip))
      return
    end
    
    ok = AnilLanRework.connect(connect_ip, player_id, player_name, player_char, true)
    if ok
      pbMessage(_INTL("Servidor iniciado! Voce é o Host em {1}.\\wt[40]\\^", connect_ip))
      AnilLanRework.request_same_map_transfer!("host_connect_same_map", 4)
      AnilLanRework.apply_pending_same_map_transfer!($scene)
    else
      pbMessage(AnilLanRework.ui_format("ERRO ao se conectar: {1}", AnilLanRework.last_error_message.to_s))
    end
  end

  def do_join_on_map
    player_id = AnilLanRework.read_cfg(AnilLanRework::PLAYER_CFG, "id", AnilLanRework.machine_token).to_s
    player_id = AnilLanRework.machine_token if player_id.empty?
    player_name = ($player&.name || "Jogador").to_s
    player_char = ($player&.multiplayer_skin || $game_player&.character_name).to_s
    saved_ip = AnilLanRework.read_cfg(AnilLanRework::IP_CFG, "ip", "127.0.0.1")
    
    pbMessage(_INTL("A procurar hosts na rede local...\\wt[30]\\^"))
    hosts = AnilLanRework.discover_hosts
    
    if hosts.empty?
      pbMessage(AnilLanRework.ui_format("Nenhum host LAN respondeu. A tentar IP salvo: {1}\\wt[30]\\^", saved_ip))
      target_ip = saved_ip
      chosen = nil
    else
      commands = hosts.map { |h| AnilLanRework.discovered_host_label(h) }
      commands << _INTL("Usar IP salvo ({1})", saved_ip)
      commands << _INTL("Cancelar")
      
      choice = pbMessage(_INTL("Escolha um Host online:"), commands, commands.length)
      if choice < 0 || choice == commands.length - 1
        return
      elsif choice == commands.length - 2
        target_ip = saved_ip
        chosen = nil
      else
        chosen = hosts[choice]
        target_ip = chosen["ip"].to_s
        AnilLanRework.write_cfg(AnilLanRework::IP_CFG, "ip", target_ip)
      end
    end
    
    ok = AnilLanRework.connect(target_ip, player_id, player_name, player_char, false)
    if ok
      pbMessage(_INTL("Conectado com sucesso!\\wt[40]\\^"))
      AnilLanRework.request_same_map_transfer!("join_connect_same_map", 4)
      AnilLanRework.apply_pending_same_map_transfer!($scene)
    else
      pbMessage(AnilLanRework.ui_format("ERRO ao conectar: {1}", AnilLanRework.last_error_message.to_s))
    end
  end

  def do_join_manual_on_map
    player_id = AnilLanRework.read_cfg(AnilLanRework::PLAYER_CFG, "id", AnilLanRework.machine_token).to_s
    player_id = AnilLanRework.machine_token if player_id.empty?
    player_name = ($player&.name || "Jogador").to_s
    player_char = ($player&.multiplayer_skin || $game_player&.character_name).to_s
    saved_ip = AnilLanRework.read_cfg(AnilLanRework::IP_CFG, "ip", "127.0.0.1")

    target_ip = pbMessageFreeText(_INTL("Digite o IP do Host:"), saved_ip, false, 20)
    return if target_ip.nil? || target_ip.strip.empty?
    target_ip = target_ip.strip

    AnilLanRework.write_cfg(AnilLanRework::IP_CFG, "ip", target_ip)
    
    ok = AnilLanRework.connect(target_ip, player_id, player_name, player_char, false)
    if ok
      pbMessage(_INTL("Conectado com sucesso!\\wt[40]\\^"))
      AnilLanRework.request_same_map_transfer!("join_manual_connect_same_map", 4)
      AnilLanRework.apply_pending_same_map_transfer!($scene)
    else
      pbMessage(AnilLanRework.ui_format("ERRO ao conectar: {1}", AnilLanRework.last_error_message.to_s))
    end
  end

  def localhost_server_ready?
    probe = TCPSocket.new("127.0.0.1", AnilLanRework::SERVER_PORT)
    probe.close
    true
  rescue
    false
  end

  def ensure_save_loaded(mode_label)
    return true if save_is_loaded?

    pbMessage(_INTL(
      "Nenhum save carregado.\nEscolha um save para usar no Multiplayer ({1}).",
      mode_label
    ))

    result = load_save_for_multiplayer
    unless result
      pbMessage(_INTL("Nenhum save selecionado. Operacao cancelada."))
      return false
    end
    true
  end

  def save_is_loaded?
    return false unless defined?($player) && $player
    return false if $player.name.to_s.empty?
    return false unless defined?($game_map) && $game_map
    true
  rescue
    false
  end

  def load_save_for_multiplayer
    scene = UI::Load.new rescue nil
    unless scene
      begin
        pbFadeOutIn { $scene = Scene_Load.new }
        return save_is_loaded?
      rescue
        return false
      end
    end

    pbFadeOutIn do
      scene.main
    end
    save_is_loaded?
  rescue => e
    AnilLanRework.log("load_save_for_multiplayer error #{e.class}: #{e.message}")
    false
  end
end

module AnilLanRework
  @popup_manager = nil

  def self.add_popup(text)
    @popup_manager&.add(text)
  end

  def self.init_popups(viewport)
    @popup_manager&.dispose
    @popup_manager = PopupManager.new(viewport)
  end

  def self.update_popups
    @popup_manager&.update
  end

  def self.dispose_popups
    @popup_manager&.dispose
    @popup_manager = nil
  end

  class PopupManager
    def initialize(viewport)
      @viewport = viewport
      @popups = []
    end

    def add(text)
      @popups << Popup.new(@viewport, text, @popups.size)
    end

    def update
      @popups.each(&:update)
      if @popups.any?(&:disposed?)
        @popups.delete_if(&:disposed?)
        # Re-posiciona os popups restantes
        @popups.each_with_index do |p, i|
          p.reposition(i)
        end
      end
    end

    def dispose
      @popups.each(&:dispose)
      @popups.clear
    end
  end

  class Popup
    attr_reader :disposed

    def initialize(viewport, text, index)
      @sprite = Sprite.new(viewport)
      @sprite.z = 100001
      @sprite.bitmap = Bitmap.new(Graphics.width / 2, 28)
      @sprite.x = 10
      reposition(index)
      
      # Fundo suave
      @sprite.bitmap.fill_rect(0, 0, @sprite.bitmap.width, 28, Color.new(0, 0, 0, 120))
      
      @sprite.bitmap.font.size = 18
      @sprite.bitmap.font.bold = true
      
      # Sombra
      @sprite.bitmap.font.color = Color.new(0, 0, 0, 200)
      @sprite.bitmap.draw_text(6, 1, @sprite.bitmap.width - 10, 28, text)
      
      # Texto
      @sprite.bitmap.font.color = Color.new(255, 255, 255)
      @sprite.bitmap.draw_text(5, 0, @sprite.bitmap.width - 10, 28, text)
      
      @timer = (Graphics.frame_count rescue 0) + (Graphics.frame_rate rescue 40) * 3
      @disposed = false
    end

    def reposition(index)
      return if @disposed
      @sprite.y = 10 + (index * 30)
    end

    def update
      return if @disposed
      if (Graphics.frame_count rescue 0) > @timer
        dispose
      end
    end

    def dispose
      return if @disposed
      @sprite.bitmap&.dispose
      @sprite.dispose
      @disposed = true
    end

    def disposed?
      @disposed
    end
  end
end

module AnilLanRework
  class Overlay
    def initialize(viewport)
      @viewport = viewport
      @sprite = Sprite.new(@viewport)
      @sprite.z = 100000
      @sprite.bitmap = Bitmap.new(Graphics.width, 160)
      @sprite.x = 10
      @sprite.y = 10
      @last_update_frame = -1
      @last_players_count = -1
      @last_ip = nil
      @visible = false
      update
    end

    def dispose
      @sprite.bitmap&.dispose
      @sprite.dispose
    end

    def update
      if !AnilLanRework.enabled? || !AnilLanRework.connected?
        @sprite.visible = false if @sprite.visible
        return
      end
      
      current_frame = Graphics.frame_count rescue 0
      players_count = AnilLanRework.players.size
      current_ip = AnilLanRework.connection&.ip
      
      if current_frame > @last_update_frame + 40 || players_count != @last_players_count || current_ip != @last_ip
        refresh
        @last_update_frame = current_frame
        @last_players_count = players_count
        @last_ip = current_ip
      end
      @sprite.visible = true unless @sprite.visible
    end

    def refresh
      bitmap = @sprite.bitmap
      bitmap.clear
      
      ip = AnilLanRework.connection&.ip.to_s
      return if ip.empty?
      
      net_type = AnilLanRework.detect_network_type(ip)
      header = "#{ip} [#{net_type}]"
      
      # Fonte base
      bitmap.font.size = 18
      bitmap.font.bold = true
      
      # Sombra do Header
      bitmap.font.color = Color.new(0, 0, 0, 180)
      bitmap.draw_text(1, 1, Graphics.width, 24, header)
      # Texto Principal do Header
      bitmap.font.color = Color.new(255, 220, 50) # Amarelo ouro
      bitmap.draw_text(0, 0, Graphics.width, 24, header)
      
      # Lista de jogadores
      bitmap.font.size = 16
      bitmap.font.bold = false
      y = 26
      
      # Jogador Local
      self_name = AnilLanRework.self_name.to_s
      self_text = "• #{self_name} (Você)"
      bitmap.font.color = Color.new(0, 0, 0, 180)
      bitmap.draw_text(1, y + 1, Graphics.width, 20, self_text)
      bitmap.font.color = Color.new(100, 255, 100) # Verde
      bitmap.draw_text(0, y, Graphics.width, 20, self_text)
      y += 20
      
      # Outros Jogadores
      AnilLanRework.players.each_value do |peer|
        next if peer.name.to_s == self_name
        peer_text = "• #{peer.name}"
        bitmap.font.color = Color.new(0, 0, 0, 180)
        bitmap.draw_text(1, y + 1, Graphics.width, 20, peer_text)
        bitmap.font.color = Color.new(255, 255, 255)
        bitmap.draw_text(0, y, Graphics.width, 20, peer_text)
        y += 20
        break if y > 140
      end
    end
  end
end

class Scene_MultiplayerLobby_Rework
  PLAYER_CFG = "multiplayer_player.txt"
  IP_CFG     = "multiplayer_ip.txt"

  def main
    @viewport = Viewport.new(0, 0, Graphics.width, Graphics.height)
    @viewport.z = 99_999
    @sprites = {}
    create_background
    create_windows
    load_config
    $anil_fade_viewport&.dispose rescue nil
    $anil_fade_viewport = nil
    Graphics.transition(20)
    @exit = false
    loop do
      Graphics.update
      Input.update
      update
      break if @exit || $scene != self
    end
    Graphics.freeze
    dispose
  end

  def main_with_action(action)
    @viewport = Viewport.new(0, 0, Graphics.width, Graphics.height)
    @viewport.z = 99_999
    @sprites = {}
    @action_succeeded = false
    create_background
    create_action_windows
    load_config
    $anil_fade_viewport&.dispose rescue nil
    $anil_fade_viewport = nil
    Graphics.transition(20)
    @exit = false

    case action
    when :host
      do_host
    when :join
      do_join
    end

    if @exit
      dispose
      return @action_succeeded
    end

    loop do
      Graphics.update
      Input.update
      update_action_result
      break if @exit || $scene != self
    end
    Graphics.freeze unless @action_succeeded
    dispose
    @action_succeeded
  end

  def create_background
    @sprites["bg"] = BitmapSprite.new(Graphics.width, Graphics.height, @viewport)
    @sprites["bg"].bitmap.fill_rect(0, 0, Graphics.width, Graphics.height, Color.new(12, 12, 28))
  end

  def create_windows
    @sprites["title"] = Window_UnformattedTextPokemon.newWithSize(
      _INTL("Multijogador LAN (Rework)"), 0, 4, Graphics.width, 40, @viewport
    )
    @sprites["title"].baseColor = Color.new(255, 220, 50)
    @sprites["status"] = Window_UnformattedTextPokemon.newWithSize(
      "", 8, 50, Graphics.width - 16, 180, @viewport
    )
    commands = [
      _INTL("Host (rework)"),
      _INTL("Entrar (rework)"),
      _INTL("Trocar Personagem"),
      _INTL("Sessoes Online"),
      _INTL("Resgatar Save"),
      _INTL("Desconectar"),
      _INTL("Fechar")
    ]
    @sprites["cmd"] = Window_CommandPokemon.new(commands)
    @sprites["cmd"].viewport = @viewport
    @sprites["cmd"].x = (Graphics.width - @sprites["cmd"].width) / 2
    @sprites["cmd"].y = 240
  end

  def create_action_windows
    @sprites["title"] = Window_UnformattedTextPokemon.newWithSize(
      _INTL("Multijogador LAN (Rework)"), 0, 4, Graphics.width, 40, @viewport
    )
    @sprites["title"].baseColor = Color.new(255, 220, 50)
    @sprites["status"] = Window_UnformattedTextPokemon.newWithSize(
      "", 8, 50, Graphics.width - 16, 220, @viewport
    )
  end

  def dispose
    pbDisposeSpriteHash(@sprites)
    @viewport.dispose
  end

  def set_status(text)
    @sprites["status"].text = text rescue nil
  end

  def load_config
    AnilLanRework.update_player_config
    @player_id   = read_cfg(PLAYER_CFG, "id", "jogador#{rand(9000) + 1000}")
    @player_name = read_cfg(PLAYER_CFG, "nome", "Treinador")
    @player_char = read_cfg(PLAYER_CFG, "char", "boy_walk")
    @server_ip   = read_cfg(IP_CFG, "ip", "127.0.0.1")
    effective_id = AnilLanRework.resolve_internal_id(@player_id)
    status = AnilLanRework.ui_format("Jogador: {1}\n", @player_name)
    status += AnilLanRework.ui_format("ID config: {1}\n", @player_id)
    status += AnilLanRework.ui_format("ID interno: {1}\n", effective_id)
    status += AnilLanRework.ui_format("IP do host: {1}\n\n", @server_ip)
    if AnilLanRework.connected?
      status += _INTL("STATUS: Conectado")
    else
      status += _INTL("STATUS: Desconectado\nEste lobby usa o rework isolado.")
    end
    set_status(status)
  end

  def read_cfg(file, key, default)
    return default unless File.exist?(file)
    File.readlines(file, encoding: "UTF-8").each do |line|
      parts = line.strip.split("=", 2)
      return parts[1].strip if parts.size == 2 && parts[0].strip == key
    end
    default
  end

  def write_cfg(file, key, value)
    rows = {}
    if File.exist?(file)
      File.readlines(file, encoding: "UTF-8").each do |line|
        parts = line.strip.split("=", 2)
        rows[parts[0].strip] = parts[1].to_s.strip if parts.size == 2
      end
    end
    rows[key.to_s] = value.to_s
    File.open(file, "wb") do |f|
      f.write(rows.map { |cfg_key, cfg_value| "#{cfg_key}=#{cfg_value}\n" }.join.encode(Encoding::UTF_8))
    end
  rescue => e
    AnilLanRework.log("write_cfg error #{e.class}: #{e.message}")
  end

  def update
    @sprites["cmd"].update
    if Input.trigger?(Input::BACK)
      pbPlayCancelSE
      @exit = true
      return
    end
    return unless Input.trigger?(Input::USE)
    pbPlayDecisionSE
    case @sprites["cmd"].index
    when 0 then do_host
    when 1 then do_join
    when 2 then do_character_select
    when 3 then do_sessions
    when 4 then do_emergency_rescue
    when 5 then do_disconnect
    when 6
      @exit = true
    end
  end

  def update_action_result
    return unless Input.trigger?(Input::BACK) || Input.trigger?(Input::USE)
    pbPlayCancelSE
    @exit = true
  end

  def resolved_player_internal_id
    AnilLanRework.resolve_internal_id(@player_id)
  rescue
    @player_id.to_s
  end

  def remember_connected_session(ip, hint = nil)
    host_id = AnilLanRework.connection&.host_id.to_s
    return if host_id.empty?
    host_name = ""
    display_id = ""
    if hint.is_a?(Hash)
      host_name = hint["host_name"].to_s
      display_id = hint["display_id"].to_s
    end
    if host_name.empty?
      peer = AnilLanRework.players[host_id]
      host_name = peer.name.to_s if peer && !peer.name.to_s.empty?
    end
    host_name = ip.to_s if host_name.empty?
    AnilLanRework::RememberedSessions.remember_session(
      ip,
      host_id: host_id,
      host_name: host_name,
      display_id: display_id,
      session_token: (AnilLanRework.connection&.session_token.to_s)
    )
  end

  def remembered_session_status_label(entry, probe)
    online = probe.is_a?(Hash) && probe["ok"] == true && probe["host_id"].to_s == entry["host_id"].to_s
    pending = probe.is_a?(Hash) ? probe["pending_amount"].to_i : 0
    state = online ? "online" : "offline"
    seller = entry["host_name"].to_s
    seller = entry["display_id"].to_s if seller.empty?
    seller = entry["host_id"].to_s if seller.empty?
    label = "#{seller} - #{entry['last_ip']} [#{state}]"
    label += " $#{pending}" if pending > 0
    label
  end

  def do_host
    # Traz a escolha do IP pro Lobby
    ips = AnilLanRework.local_ipv4_candidates
    ip_commands = ips.map { |ip| "#{ip} [#{AnilLanRework.detect_network_type(ip)}]" }
    ip_commands << _INTL("Todas as redes (0.0.0.0)")
    ip_commands << _INTL("Cancelar")

    choice = pbMessage(_INTL("Em qual rede deseja abrir o servidor?"), ip_commands, ip_commands.length)
    return if choice < 0 || choice == ip_commands.length - 1

    bind_ip = (choice == ip_commands.length - 2) ? "0.0.0.0" : ips[choice]
    connect_ip = (bind_ip == "0.0.0.0") ? "127.0.0.1" : bind_ip

    set_status(_INTL("A iniciar servidor em {1}...", bind_ip))
    Graphics.update

    unless @server_thread&.alive?
      server_error = nil
      @server_thread = Thread.new do
        begin
          LanCableReworkServer.new(bind_ip).run
        rescue => e
          server_error = "#{e.class}: #{e.message}"
          AnilLanRework.log("server thread error #{e.class}: #{e.message}")
        end
      end

      ready = false
      start_time = Time.now.to_f
      while Time.now.to_f - start_time < 3.0
        break unless @server_thread&.alive?
        begin
          probe = TCPSocket.new(connect_ip, AnilLanRework::SERVER_PORT)
          probe.close
          ready = true
          break
        rescue => e
          sleep(0.05)
        end
      end
      
      unless ready
        set_status(AnilLanRework.ui_format("ERRO: servidor nao iniciou no IP {1}.\nPressione X/Z para fechar.", bind_ip))
        return
      end
    end

    ok = begin
      AnilLanRework.connect(connect_ip, @player_id, @player_name, @player_char, true)
    rescue => e
      false
    end

    if ok
      @action_succeeded = true
      set_status(AnilLanRework.ui_format(
        "Servidor do rework iniciado em {1}. Es o host desta sessao.",
        connect_ip
      ))
      Graphics.update
      AnilLanRework.request_same_map_transfer!("host_connect_same_map", 4)
      $scene = Scene_Map.new
      @exit = true
    else
      set_status(AnilLanRework.ui_format("ERRO: {1}\n\nPressiona X/Z para fechar.", AnilLanRework.last_error_message.to_s))
    end
  end

  def do_character_select
    pbFadeOutIn do
      AnilLanRework.clear_input_buffer
      scene = Scene_CharacterSelect.new
      scene.main
      AnilLanRework.clear_input_buffer
      # Re-carrega configurações após a mudança de personagem
      load_config
    end
  end

  def do_join
    set_status(_INTL("A procurar hosts na rede local..."))
    Graphics.update

    hosts = AnilLanRework.discover_hosts
    
    if hosts.empty?
      set_status(AnilLanRework.ui_format(
        "Nenhum host LAN respondeu.\nA tentar IP salvo: {1}...",
        @server_ip
      ))
      Graphics.update
      target_ip = @server_ip.to_s
      chosen = nil
    else
      commands = hosts.map { |h| AnilLanRework.discovered_host_label(h) }
      commands << _INTL("Usar IP salvo ({1})", @server_ip)
      commands << _INTL("Cancelar")
      
      choice = pbMessage(_INTL("Escolha um Host online:"), commands, commands.length)
      if choice < 0 || choice == commands.length - 1
        @exit = true
        return
      elsif choice == commands.length - 2
        target_ip = @server_ip.to_s
        chosen = nil
      else
        chosen = hosts[choice]
        target_ip = chosen["ip"].to_s
        @server_ip = target_ip
        write_cfg(IP_CFG, "ip", @server_ip)
      end
    end
    Graphics.update

    ok = begin
      AnilLanRework.connect(target_ip, @player_id, @player_name, @player_char, false)
    rescue Errno::EPIPE, Errno::ECONNRESET, IOError => e
      AnilLanRework.log("join connect broken pipe #{e.class}: #{e.message}")
      false
    rescue => e
      AnilLanRework.log("join connect error #{e.class}: #{e.message}")
      false
    end

    if ok
      @action_succeeded = true
      remember_connected_session(target_ip, chosen)
      net_type = AnilLanRework.detect_network_type(target_ip)
      set_status(AnilLanRework.ui_format("Ligado ao rework via {1} ({2}).", net_type, target_ip))
      Graphics.update
      if $joiplay
        AnilLanRework.log("joiplay join_connect: queueing same-map transfer")
      end
      AnilLanRework.request_same_map_transfer!("join_connect_same_map", 4)
      $scene = Scene_Map.new
      @exit = true
    else
      set_status(AnilLanRework.ui_format(
        "ERRO: {1}\n\nPressiona X/Z para fechar.",
        AnilLanRework.last_error_message.to_s
      ))
    end
  end

  def do_sessions
    entries = AnilLanRework::RememberedSessions.load_entries
    if entries.empty?
      set_status(_INTL("Ainda nao ha sessoes guardadas."))
      return
    end
    set_status(_INTL("A consultar sessoes guardadas..."))
    Graphics.update
    player_internal_id = resolved_player_internal_id
    probes = entries.map { |entry| AnilLanRework::RememberedSessions.probe_session(entry, player_internal_id) }
    commands = entries.each_with_index.map { |entry, idx| remembered_session_status_label(entry, probes[idx]) }
    commands << _INTL("Cancelar")
    choice = pbMessage(_INTL("Sessoes Online"), commands, commands.length)
    return if choice < 0 || choice >= entries.length

    entry = entries[choice]
    probe = probes[choice]
    if probe.is_a?(Hash) && !probe["host_name"].to_s.empty?
      entry = AnilLanRework::RememberedSessions.remember_session(
        entry["last_ip"],
        host_id: entry["host_id"],
        host_name: probe["host_name"],
        display_id: entry["display_id"],
        session_token: entry["session_token"]
      ) || entry
    end

    action = pbMessage(
      AnilLanRework.ui_format("Sessao: {1}", AnilLanRework::RememberedSessions.host_label(entry)),
      [_INTL("Entrar"), _INTL("Sincronizar creditos"), _INTL("Esquecer"), _INTL("Cancelar")],
      4
    )
    case action
    when 0
      if AnilLanRework.connected?
        set_status(_INTL("Desconecta da sessao atual antes de entrar noutra sessao guardada."))
        return
      end
      target_ip = entry["last_ip"].to_s
      set_status(AnilLanRework.ui_format("A ligar a sessao guardada em {1}...", target_ip))
      Graphics.update
      if AnilLanRework.connect(target_ip, @player_id, @player_name, @player_char, false)
        remember_connected_session(target_ip, probe)
        set_status(_INTL("Ligado a sessao guardada."))
        Graphics.update
        AnilLanRework.request_same_map_transfer!("join_saved_session_same_map", 4)
        $scene = Scene_Map.new
        @exit = true
      else
        set_status(AnilLanRework.ui_format("ERRO: {1}", AnilLanRework.last_error_message.to_s))
      end
    when 1
      set_status(AnilLanRework.ui_format("A sincronizar creditos com {1}...", entry["last_ip"]))
      Graphics.update
      packet = AnilLanRework::RememberedSessions.pull_saved_payout(entry, player_internal_id)
      if packet.is_a?(Hash) && packet["ok"] == true
        if packet["amount"].to_i > 0
          AnilLanRework::RememberedSessions.remember_session(
            entry["last_ip"],
            host_id: entry["host_id"],
            host_name: packet["host_name"].to_s.empty? ? entry["host_name"].to_s : packet["host_name"].to_s,
            display_id: entry["display_id"],
            session_token: entry["session_token"]
          )
          amount = AnilLanRework::MailboxSync.apply_results([{
            "host_id"   => entry["host_id"].to_s,
            "host_name" => packet["host_name"].to_s,
            "last_ip"   => entry["last_ip"].to_s,
            "amount"    => packet["amount"].to_i
          }])
          set_status(AnilLanRework.ui_format("Sincronizacao concluida. Recebeste ${1}.", amount))
        else
          set_status(_INTL("Nao ha creditos pendentes nessa sessao."))
        end
      else
        set_status(_INTL("Sessao offline, diferente da guardada ou inacessivel neste momento."))
      end
    when 2
      AnilLanRework::RememberedSessions.forget_session(entry["host_id"])
      set_status(_INTL("Sessao removida da lista do F5."))
    end
  end

  def do_emergency_rescue
    rescue_loc = nil
    if $PokemonGlobal&.pokecenterMapId && $PokemonGlobal.pokecenterMapId.to_i >= 0
      rescue_loc = {
        :map_id => $PokemonGlobal.pokecenterMapId.to_i,
        :x      => $PokemonGlobal.pokecenterX.to_i,
        :y      => $PokemonGlobal.pokecenterY.to_i,
        :dir    => $PokemonGlobal.pokecenterDirection.to_i
      }
    else
      home = GameData::PlayerMetadata.get($player.character_ID)&.home rescue nil
      home = GameData::Metadata.get.home if !home
      if home
        rescue_loc = {
          :map_id => home[0].to_i,
          :x      => home[1].to_i,
          :y      => home[2].to_i,
          :dir    => home[3].to_i
        }
      end
    end

    unless rescue_loc
      set_status(_INTL("Nao foi encontrado ponto seguro para resgate neste save."))
      return
    end

    label = AnilLanRework.ui_format("mapa {1} ({2}, {3})", rescue_loc[:map_id], rescue_loc[:x], rescue_loc[:y])
    return unless pbConfirmMessage(AnilLanRework.ui_format("Resgatar este save para {1}?", label))

    AnilLanRework.pending_return_location = rescue_loc
    AnilLanRework.request_map_graphics_refresh!("manual_rescue", 4)
    set_status(AnilLanRework.ui_format("Resgate agendado para {1}.", label))
    AnilLanRework.fade_to_black_and_freeze
    $scene = Scene_Map.new
  rescue => e
    AnilLanRework.log("emergency rescue error #{e.class}: #{e.message}")
    set_status(_INTL("Falha ao preparar o resgate deste save."))
  end

  def do_disconnect
    if AnilLanRework.connected?
      AnilLanRework.disconnect
      set_status(_INTL("Desconectado do rework."))
    else
      set_status(_INTL("Nao ha nenhuma sessao rework ativa."))
    end
  end
end

if defined?(MenuHandlers)
  MenuHandlers.add(:pause_menu, :multiplayer_cable_rework, {
    "name"  => _INTL("Multijogador (Rework)"),
    "order" => 56,
    "effect" => proc { |menu|
      pbPlayDecisionSE
      Scene_Map_MultiplayerMainMenu.open
      menu.pbRefresh
      next false
    }
  })
end

#===============================================================================
# Coop local world patches
# - Desliga o WorldSync continuo para o coop atual.
# - Persiste progresso cooperativo no save local de cada jogador.
# - Exponibiliza helpers para eventos roteirizados aguardarem o parceiro.
#===============================================================================
module AnilLanRework
  COOP_LOCAL_WORLD_MODE = true unless const_defined?(:COOP_LOCAL_WORLD_MODE)

  def self.coop_local_world?
    COOP_LOCAL_WORLD_MODE == true
  end

  def self.world_sync_enabled?
    !coop_local_world?
  end
end

module AnilLanRework
  module WorldSync
    class << self
      alias anil_coop_world_original_send_snapshot_if_host send_snapshot_if_host unless method_defined?(:anil_coop_world_original_send_snapshot_if_host)
      alias anil_coop_world_original_send_event_stream_if_host send_event_stream_if_host unless method_defined?(:anil_coop_world_original_send_event_stream_if_host)
      alias anil_coop_world_original_queue_snapshot queue_snapshot unless method_defined?(:anil_coop_world_original_queue_snapshot)
      alias anil_coop_world_original_queue_event_stream queue_event_stream unless method_defined?(:anil_coop_world_original_queue_event_stream)
      alias anil_coop_world_original_apply_pending_snapshot apply_pending_snapshot unless method_defined?(:anil_coop_world_original_apply_pending_snapshot)
      alias anil_coop_world_original_apply_pending_event_stream apply_pending_event_stream unless method_defined?(:anil_coop_world_original_apply_pending_event_stream)
      alias anil_coop_world_original_authoritative_for? authoritative_for? unless method_defined?(:anil_coop_world_original_authoritative_for?)
      alias anil_coop_world_original_remote_spawn_authority_active? remote_spawn_authority_active? unless method_defined?(:anil_coop_world_original_remote_spawn_authority_active?)

      def send_snapshot_if_host
        return unless AnilLanRework.world_sync_enabled?
        anil_coop_world_original_send_snapshot_if_host
      end

      def send_event_stream_if_host
        return unless AnilLanRework.world_sync_enabled?
        anil_coop_world_original_send_event_stream_if_host
      end

      def queue_snapshot(packet)
        if !AnilLanRework.world_sync_enabled?
          @pending_snapshot = nil
          return
        end
        anil_coop_world_original_queue_snapshot(packet)
      end

      def queue_event_stream(packet)
        if !AnilLanRework.world_sync_enabled?
          @pending_event_stream = nil
          return
        end
        anil_coop_world_original_queue_event_stream(packet)
      end

      def apply_pending_snapshot
        if !AnilLanRework.world_sync_enabled?
          @pending_snapshot = nil
          return
        end
        anil_coop_world_original_apply_pending_snapshot
      end

      def apply_pending_event_stream
        if !AnilLanRework.world_sync_enabled?
          @pending_event_stream = nil
          return
        end
        anil_coop_world_original_apply_pending_event_stream
      end

      def authoritative_for?(map_id)
        return false unless AnilLanRework.world_sync_enabled?
        anil_coop_world_original_authoritative_for?(map_id)
      end

      def remote_spawn_authority_active?(map_id)
        return false unless AnilLanRework.world_sync_enabled?
        anil_coop_world_original_remote_spawn_authority_active?(map_id)
      end
    end
  end
end

module AnilLanRework
  module CoopWorld
    @pending_event_state = {}
    @pending_event_starts = {}

    class << self
      def storage
        return empty_storage unless defined?($PokemonGlobal) && $PokemonGlobal
        data = $PokemonGlobal.instance_variable_get(:@anil_coop_world_progress)
        unless data.is_a?(Hash)
          data = empty_storage
          $PokemonGlobal.instance_variable_set(:@anil_coop_world_progress, data)
        end
        data["trainers"] ||= {}
        data["events"] ||= {}
        data
      rescue
        empty_storage
      end

      def empty_storage
        { "trainers" => {}, "events" => {} }
      end

      def peer_on_same_map(peer_id = nil)
        if peer_id
          peer = AnilLanRework.players[peer_id.to_s]
          return peer if peer && peer.map_id.to_i == ($game_map&.map_id.to_i)
          return nil
        end
        current_map_id = $game_map&.map_id.to_i
        return nil if current_map_id.to_i <= 0
        AnilLanRework.players.values.find do |peer|
          next false unless peer
          next false if peer.internal_id.to_s.empty? || peer.internal_id.to_s == AnilLanRework.self_internal_id.to_s
          peer.map_id.to_i == current_map_id
        end
      rescue
        nil
      end

      def normalize_event_key(event_key)
        event_key.to_s.strip
      end

      def trainer_key(map_id: nil, event_id: nil, trainer_type: nil, trainer_name: nil)
        map_part = map_id.to_i > 0 ? map_id.to_i : ($game_map&.map_id.to_i)
        pieces = ["map:#{map_part}"]
        pieces << "event:#{event_id.to_i}" if event_id.to_i > 0
        pieces << "type:#{trainer_type.to_s}" unless trainer_type.to_s.empty?
        pieces << "name:#{trainer_name.to_s.strip.downcase}" unless trainer_name.to_s.strip.empty?
        pieces.join("|")
      end

      def trainer_key_for(trainer, map_id = nil)
        return nil unless trainer
        trainer_type = nil
        trainer_name = nil
        trainer_event = nil
        trainer_type = trainer.trainer_type if trainer.respond_to?(:trainer_type)
        trainer_name = trainer.name if trainer.respond_to?(:name)
        trainer_event = trainer.id if trainer.respond_to?(:id)
        trainer_key(
          map_id: map_id,
          event_id: trainer_event,
          trainer_type: trainer_type,
          trainer_name: trainer_name
        )
      rescue
        nil
      end

      def trainer_defeated?(trainer_key_value)
        key = trainer_key_value.to_s
        return false if key.empty?
        storage["trainers"][key] == true
      rescue
        false
      end

      def event_completed?(event_key)
        key = normalize_event_key(event_key)
        return false if key.empty?
        entry = storage["events"][key]
        entry.is_a?(Hash) && entry["completed"] == true
      rescue
        false
      end

      def build_sync_payload(switch_ids: [], self_switches: [], variable_ids: [])
        payload = {}
        switch_payload = {}
        Array(switch_ids).each do |switch_id|
          idx = switch_id.to_i
          next if idx <= 0
          switch_payload[idx.to_s] = ($game_switches[idx] rescue false) ? true : false
        end
        payload["switches"] = switch_payload unless switch_payload.empty?

        self_switch_payload = {}
        Array(self_switches).each do |entry|
          next unless entry.is_a?(Array) && entry.length >= 3
          map_id = entry[0].to_i
          event_id = entry[1].to_i
          letter = entry[2].to_s
          next if map_id <= 0 || event_id <= 0 || letter.empty?
          key = "#{map_id}_#{event_id}_#{letter}"
          self_switch_payload[key] = ($game_self_switches[[map_id, event_id, letter]] rescue false) ? true : false
        end
        payload["self_switches"] = self_switch_payload unless self_switch_payload.empty?

        variable_payload = {}
        Array(variable_ids).each do |variable_id|
          idx = variable_id.to_i
          next if idx <= 0
          variable_payload[idx.to_s] = $game_variables[idx] rescue nil
        end
        payload["variables"] = variable_payload unless variable_payload.empty?
        payload
      rescue => e
        AnilLanRework.log("coop build_sync_payload error #{e.class}: #{e.message}")
        {}
      end

      def apply_payload(payload)
        return if !payload.is_a?(Hash) || payload.empty?

        if payload["switches"].is_a?(Hash)
          payload["switches"].each do |key, value|
            $game_switches[key.to_i] = value rescue nil
          end
        end

        if payload["self_switches"].is_a?(Hash)
          payload["self_switches"].each do |key, value|
            parts = key.to_s.split("_", 3)
            next unless parts.length == 3
            $game_self_switches[[parts[0].to_i, parts[1].to_i, parts[2]]] = value rescue nil
          end
        end

        if payload["variables"].is_a?(Hash)
          payload["variables"].each do |key, value|
            $game_variables[key.to_i] = value rescue nil
          end
        end

        $game_map.need_refresh = true rescue nil
      rescue => e
        AnilLanRework.log("coop apply_payload error #{e.class}: #{e.message}")
      end

      def send_progress_packet(peer_id, trainers: nil, events: nil)
        return unless AnilLanRework.connected?
        return if peer_id.to_s.empty?
        payload = { "to_id" => peer_id.to_s }
        payload["trainers"] = Array(trainers).map(&:to_s).reject(&:empty?) if trainers
        payload["events"] = Array(events) if events
        AnilLanRework.connection.send_packet("coop_progress_sync", payload)
      rescue => e
        AnilLanRework.log("coop send_progress_packet error #{e.class}: #{e.message}")
      end

      def mark_trainers_defeated(trainer_keys, peer_id: nil, sync: true)
        keys = Array(trainer_keys).map(&:to_s).reject(&:empty?).uniq
        return if keys.empty?
        keys.each { |key| storage["trainers"][key] = true }
        if sync
          peer = peer_on_same_map(peer_id) || AnilLanRework.players[peer_id.to_s]
          send_progress_packet(peer&.internal_id, trainers: keys)
        end
      rescue => e
        AnilLanRework.log("coop mark_trainers_defeated error #{e.class}: #{e.message}")
      end

      def complete_scripted_event(event_key, payload: nil, switch_ids: [], self_switches: [], variable_ids: [], peer_id: nil, sync: true)
        key = normalize_event_key(event_key)
        return false if key.empty?
        payload = build_sync_payload(switch_ids: switch_ids, self_switches: self_switches, variable_ids: variable_ids) if payload.nil?
        storage["events"][key] = {
          "completed" => true,
          "payload"    => payload
        }
        apply_payload(payload)
        if sync
          peer = peer_on_same_map(peer_id) || AnilLanRework.players[peer_id.to_s]
          if peer
            send_progress_packet(peer.internal_id, events: [{ "key" => key, "payload" => payload }])
            send_event_signal(key, "complete", peer.internal_id, payload: payload)
          end
        end
        true
      rescue => e
        AnilLanRework.log("coop complete_scripted_event error #{e.class}: #{e.message}")
        false
      end

      def event_start_authority?(peer_id)
        return true if AnilLanRework.respond_to?(:primary_host?) && AnilLanRework.primary_host?
        AnilLanRework.self_internal_id.to_s <= peer_id.to_s
      rescue
        true
      end

      def remote_ready_for_event?(event_key, peer_id, map_id)
        entry = @pending_event_state.dig(event_key.to_s, peer_id.to_s)
        return false unless entry.is_a?(Hash)
        entry["state"].to_s == "ready" && entry["map_id"].to_i == map_id.to_i
      end

      def send_event_signal(event_key, state, peer_id, payload: nil, map_id: nil)
        return unless AnilLanRework.connected?
        return if peer_id.to_s.empty?
        packet = {
          "to_id"     => peer_id.to_s,
          "event_key" => event_key.to_s,
          "state"     => state.to_s,
          "map_id"    => (map_id || ($game_map&.map_id)).to_i
        }
        packet["payload"] = payload if payload
        AnilLanRework.connection.send_packet("coop_event_signal", packet)
      rescue => e
        AnilLanRework.log("coop send_event_signal error #{e.class}: #{e.message}")
      end

      def wait_for_partner(event_key, wait_message: nil, peer_id: nil)
        return true unless AnilLanRework.connected?
        key = normalize_event_key(event_key)
        return true if key.empty?
        peer = peer_on_same_map(peer_id)
        message = wait_message.to_s.empty? ? _INTL("Aguardando outro jogador...") : wait_message.to_s
        unless peer
          pbMessage(message) rescue nil
          return false
        end

        map_id = $game_map&.map_id.to_i
        @pending_event_state[key] ||= {}
        @pending_event_state[key][AnilLanRework.self_internal_id.to_s] = {
          "state"  => "ready",
          "map_id" => map_id
        }
        send_event_signal(key, "ready", peer.internal_id, map_id: map_id)

        if remote_ready_for_event?(key, peer.internal_id, map_id) && event_start_authority?(peer.internal_id)
          @pending_event_starts[key] = true
          send_event_signal(key, "start", peer.internal_id, map_id: map_id)
        end

        started = @pending_event_starts.delete(key) == true
        return true if started

        pbMessage(message) do
          loop do
            started = true if @pending_event_starts.delete(key) == true
            break if started
            break unless AnilLanRework.connected?
            break unless $scene.is_a?(Scene_Map)
            AnilLanRework::BattleSync.pump_network rescue nil
            Graphics.update
            Input.update
          end
        end
        started
      rescue => e
        AnilLanRework.log("coop wait_for_partner error #{e.class}: #{e.message}")
        false
      end

      def finish_coop_battle(ctx)
        return unless ctx && ctx.mode == :coop
        trainer_keys = Array(ctx.rules && (ctx.rules["coop_trainer_keys"] || ctx.rules[:coop_trainer_keys]))
        return if trainer_keys.empty?
        mark_trainers_defeated(trainer_keys, peer_id: ctx.partner_id, sync: true)
      rescue => e
        AnilLanRework.log("coop finish_coop_battle error #{e.class}: #{e.message}")
      end

      def on_packet(packet)
        return unless packet.is_a?(Hash)
        case packet["type"].to_s
        when "coop_progress_sync"
          Array(packet["trainers"]).each do |trainer_key_value|
            next if trainer_key_value.to_s.empty?
            storage["trainers"][trainer_key_value.to_s] = true
          end
          Array(packet["events"]).each do |entry|
            next unless entry.is_a?(Hash)
            key = normalize_event_key(entry["key"])
            next if key.empty?
            storage["events"][key] = {
              "completed" => true,
              "payload"    => entry["payload"]
            }
            apply_payload(entry["payload"])
          end
        when "coop_event_signal"
          key = normalize_event_key(packet["event_key"])
          return if key.empty?
          @pending_event_state[key] ||= {}
          @pending_event_state[key][packet["sender_id"].to_s] = {
            "state"  => packet["state"].to_s,
            "map_id" => packet["map_id"].to_i
          }
          case packet["state"].to_s
          when "start"
            @pending_event_starts[key] = true
          when "complete"
            complete_scripted_event(key, payload: packet["payload"], peer_id: nil, sync: false)
          end
        end
      rescue => e
        AnilLanRework.log("coop on_packet error #{e.class}: #{e.message}")
      end
    end
  end
end

module AnilLanRework
  module BattleSync
    class << self
      alias anil_coop_world_original_request_coop_battle request_coop_battle unless method_defined?(:anil_coop_world_original_request_coop_battle)
      alias anil_coop_world_original_start_coop_battle start_coop_battle unless method_defined?(:anil_coop_world_original_start_coop_battle)

      def request_coop_battle(kind:, foe_party: nil, foe_trainers: nil, can_override: false)
        return nil if local_player_busy?
        peer = nearby_peer_on_same_map(include_unavailable: true)
        return nil unless peer
        battle_id = build_battle_id(kind.to_s)
        seed = rand(0x3FFF_FFFF)
        trainer_keys = Array(foe_trainers).map { |trainer| AnilLanRework::CoopWorld.trainer_key_for(trainer) }.compact
        rules = {}
        rules["coop_trainer_keys"] = trainer_keys unless trainer_keys.empty?
        AnilLanRework.log("request_coop_battle start battle_id=#{battle_id} kind=#{kind} peer=#{peer.internal_id} foes=#{Array(foe_party).length} trainer_keys=#{trainer_keys.inspect}")
        AnilLanRework.connection.send_packet("battle_request",
          "to_id"         => peer.internal_id,
          "battle_id"     => battle_id,
          "kind"          => kind.to_s,
          "seed"          => seed,
          "can_override"  => can_override ? true : false,
          "foes"          => AnilLanRework::Serializer.serialize_party(foe_party),
          "foe_trainers"  => AnilLanRework::Serializer.serialize_trainers(foe_trainers),
          "trainer_keys"  => trainer_keys,
          "party"         => AnilLanRework::Serializer.serialize_party($player.party)
        )
        AnilLanRework.connection.flush_batch
        response = wait_for_battle_response(battle_id)
        AnilLanRework.log("request_coop_battle response battle_id=#{battle_id} accepted=#{response.is_a?(Hash) ? response['accepted'].inspect : response.inspect}")
        accepted = response.is_a?(Hash) ? (response["accepted"] == true || response["accepted"] == "true") : (response == true)
        if accepted == true
          peer.party_blob = Array(response["party"]) if response.is_a?(Hash) && response["party"]
          activate_context(
            battle_id: battle_id,
            mode: :coop,
            client_index: 0,
            partner_id: peer.internal_id,
            seed: seed,
            rules: rules,
            foe_party: foe_party
          )
          inject_partner(peer, nil, battle_id)
          return { battle_id: battle_id, seed: seed, peer: peer }
        end
        unavailable_reason = battle_response_unavailable_reason(response)
        if unavailable_reason
          notify_unavailable_peer(peer, unavailable_reason)
          return false
        end
        if response.is_a?(Hash) && response.key?("accepted") && accepted == false
          pbMessage(_INTL("Convite recusado.")) rescue nil
          return :declined
        end
        nil
      end

      def start_coop_battle(packet)
        sender_id = packet["sender_id"].to_s
        peer = AnilLanRework.players[sender_id]
        return unless peer
        trainer_keys = Array(packet["trainer_keys"]).map(&:to_s).reject(&:empty?)
        rules = {}
        rules["coop_trainer_keys"] = trainer_keys unless trainer_keys.empty?
        AnilLanRework.log("start_coop_battle battle_id=#{packet['battle_id']} kind=#{packet['kind']} peer=#{sender_id} foes=#{Array(packet['foes']).length} trainer_keys=#{trainer_keys.inspect}")
        activate_context(
          battle_id: packet["battle_id"].to_s,
          mode: :coop,
          client_index: 1,
          partner_id: sender_id,
          seed: packet["seed"].to_i,
          rules: rules,
          foe_party: nil
        )
        inject_partner(peer, packet["party"], packet["battle_id"])
        if packet["kind"].to_s == "trainer"
          trainers = AnilLanRework::Serializer.deserialize_trainers(packet["foe_trainers"])
          ensure_trainer_rule
          if TrainerBattle.respond_to?(:anil_rework_original_start_core)
            TrainerBattle.anil_rework_original_start_core(*trainers)
          elsif TrainerBattle.respond_to?(:start_core)
            TrainerBattle.start_core(*trainers)
          end
        else
          foes = AnilLanRework::Serializer.deserialize_party(packet["foes"])
          ensure_wild_rule(foes)
          if WildBattle.respond_to?(:anil_rework_original_start)
            foes.empty? ? WildBattle.anil_rework_original_start(can_override: packet["can_override"] == true) :
                          WildBattle.anil_rework_original_start(*foes, can_override: packet["can_override"] == true)
          else
            foes.empty? ? WildBattle.start(can_override: packet["can_override"] == true) :
                          WildBattle.start(*foes, can_override: packet["can_override"] == true)
          end
        end
      rescue => e
        AnilLanRework.log("start_coop_battle error #{e}")
        $game_temp.clear_battle_rules rescue nil
        remove_partner
        clear_context
        AnilLanRework.request_map_graphics_refresh!("coop_start_error", 3)
      end
    end
  end
end

module AnilLanRework
  module Router
    class << self
      alias anil_coop_world_original_route_packet route_packet unless method_defined?(:anil_coop_world_original_route_packet)

      def route_packet(packet)
        packet_type = packet["type"].to_s
        if packet_type == "coop_progress_sync" || packet_type == "coop_event_signal"
          merge_peer_from_packet(packet)
          AnilLanRework::CoopWorld.on_packet(packet)
          return
        end
        anil_coop_world_original_route_packet(packet)
      end
    end
  end
end

if defined?(Battle)
  class Battle
    alias anil_coop_world_original_pbEndOfBattle pbEndOfBattle unless method_defined?(:anil_coop_world_original_pbEndOfBattle)

    def pbEndOfBattle(*args)
      ctx = AnilLanRework::BattleSync.active_context
      result = anil_coop_world_original_pbEndOfBattle(*args)
      if ctx && ctx.mode == :coop && result == 1
        AnilLanRework::CoopWorld.finish_coop_battle(ctx)
      end
      result
    end
  end
end

class Interpreter
  def pbCoopEventKey(event_key = nil)
    key = event_key.to_s.strip
    return key unless key.empty?
    "story:map:#{@map_id}:event:#{@event_id}"
  end

  def pbCoopWaitForPartner(event_key = nil, wait_message = nil)
    AnilLanRework::CoopWorld.wait_for_partner(
      pbCoopEventKey(event_key),
      wait_message: wait_message
    )
  end

  def pbCoopWaitForPartner!(event_key = nil, wait_message = nil)
    started = pbCoopWaitForPartner(event_key, wait_message)
    @index = @list.length unless started
    started
  end

  def pbCoopCompleteEvent(event_key = nil, switch_ids: [], self_switches: nil, variable_ids: [])
    tracked_self_switches = self_switches || [[@map_id, @event_id, "A"]]
    AnilLanRework::CoopWorld.complete_scripted_event(
      pbCoopEventKey(event_key),
      switch_ids: switch_ids,
      self_switches: tracked_self_switches,
      variable_ids: variable_ids
    )
  end

  def pbCoopEventCompleted?(event_key = nil)
    AnilLanRework::CoopWorld.event_completed?(pbCoopEventKey(event_key))
  end
end


# ============================================================================
# Scene_CharacterSelect - Tela de selecao de personagem com sprite animado
# ============================================================================
class Scene_CharacterSelect
  ANIM_SPEED = 12  # frames por quadro de animacao
  SPRITE_SCALE = 1  # escala do sprite do personagem
  PANEL_MARGIN = 36
  PANEL_TOP = 40
  FOOTER_HEIGHT = 96

  def initialize
    @index = 0
    @chars = AnilLanRework.available_characters
    @current_skin = ($game_player&.character_name).to_s rescue "POKEMONTRAINER_RojoNeutro"
    @current_multiplayer_skin = ($player&.multiplayer_skin).to_s rescue ""
    @current_player_meta_id = ($player&.character_ID rescue nil)
    @input_cooldown = 0
    @chars.each_with_index do |entry, idx|
      entry_meta_id = entry["player_meta_id"]
      if entry_meta_id && @current_multiplayer_skin.empty? && @current_player_meta_id.to_i == entry_meta_id.to_i
        @index = idx
        break
      end
      compare_name = @current_multiplayer_skin.empty? ? @current_skin : @current_multiplayer_skin
      if entry["char_name"].to_s == compare_name.to_s
        @index = idx
        break
      end
    end
    @exit = false
  end

  def main
    @viewport = Viewport.new(0, 0, Graphics.width, Graphics.height)
    @viewport.z = 99_999
    @sprites = {}
    create_background
    create_trainer_image
    create_character_sprite
    create_ui
    @anim_frame = 0
    @anim_counter = 0
    @input_cooldown = 6
    $anil_fade_viewport&.dispose rescue nil
    $anil_fade_viewport = nil
    @exit = false
    loop do
      Graphics.update
      Input.update
      update
      break if @exit
    end
    dispose
  end

  def create_background
    @sprites["bg"] = BitmapSprite.new(Graphics.width, Graphics.height, @viewport)
    bmp = @sprites["bg"].bitmap
    Graphics.height.times do |y|
      r = 10 + (y * 14 / Graphics.height)
      g = 12 + (y * 10 / Graphics.height)
      b = 24 + (y * 24 / Graphics.height)
      bmp.fill_rect(0, y, Graphics.width, 1, Color.new(r, g, b))
    end
    panel_x = PANEL_MARGIN
    panel_y = PANEL_TOP
    panel_w = Graphics.width - (PANEL_MARGIN * 2)
    panel_h = Graphics.height - PANEL_TOP - FOOTER_HEIGHT
    fill = Color.new(8, 12, 28, 180)
    border = Color.new(90, 170, 255, 200)
    accent = Color.new(255, 220, 72, 180)
    bmp.fill_rect(panel_x, panel_y, panel_w, panel_h, fill)
    bmp.fill_rect(panel_x, panel_y, panel_w, 2, border)
    bmp.fill_rect(panel_x, panel_y + panel_h - 2, panel_w, 2, border)
    bmp.fill_rect(panel_x, panel_y, 2, panel_h, border)
    bmp.fill_rect(panel_x + panel_w - 2, panel_y, 2, panel_h, border)
    bmp.fill_rect(panel_x + 20, panel_y + 42, panel_w - 40, 2, accent)
    bmp.fill_rect(panel_x + 20, Graphics.height - FOOTER_HEIGHT - 12, panel_w - 40, 2, accent)
  end

  def create_trainer_image
    @sprites["trainer"] = Sprite.new(@viewport)
    load_trainer_image
  end

  def load_trainer_image
    entry = @chars[@index]
    skin_name = entry["trainer_sprite"].to_s
    begin
      bmp = nil
      bmp = RPG::Cache.load_bitmap("Graphics/Trainers/", skin_name) rescue nil unless skin_name.empty?
      if bmp
        @sprites["trainer"].bitmap = bmp
        max_w = ((Graphics.width - (PANEL_MARGIN * 2)) * 0.42).to_i
        max_h = Graphics.height - PANEL_TOP - FOOTER_HEIGHT - 56
        zoom_x = max_w.to_f / bmp.width.to_f
        zoom_y = max_h.to_f / bmp.height.to_f
        zoom = [zoom_x, zoom_y, 1.0].min
        zoom = 1.0 if zoom <= 0
        display_w = (bmp.width * zoom).to_i
        display_h = (bmp.height * zoom).to_i
        @sprites["trainer"].zoom_x = zoom
        @sprites["trainer"].zoom_y = zoom
        @sprites["trainer"].opacity = 72
        @sprites["trainer"].x = Graphics.width - PANEL_MARGIN - display_w - 18
        @sprites["trainer"].y = PANEL_TOP + 58 + ((max_h - display_h) / 2)
        @sprites["trainer"].z = 5
      else
        @sprites["trainer"].bitmap = nil
        @sprites["trainer"].zoom_x = 1.0
        @sprites["trainer"].zoom_y = 1.0
      end
    rescue
      @sprites["trainer"].bitmap = nil
      @sprites["trainer"].zoom_x = 1.0
      @sprites["trainer"].zoom_y = 1.0
    end
  end

  def create_character_sprite
    @sprites["char"] = Sprite.new(@viewport)
    @sprites["char"].z = 10
    load_character_sprite
  end

  def load_character_sprite
    skin_name = @chars[@index]["char_name"].to_s
    begin
      bmp = RPG::Cache.load_bitmap(AnilLanRework::SKINS_FOLDER, skin_name) rescue nil
      bmp = RPG::Cache.load_bitmap("Graphics/Characters/", skin_name) rescue nil unless bmp
      @char_bitmap = bmp
      old_bitmap = @sprites["char"].bitmap
      old_bitmap.dispose if old_bitmap && !old_bitmap.disposed?
      if bmp
        @cw = bmp.width / 4
        @ch = bmp.height / 4
        @sprites["char"].bitmap = Bitmap.new(@cw * SPRITE_SCALE, @ch * SPRITE_SCALE)
        @anim_frame = 0
        update_character_frame
      else
        @sprites["char"].bitmap = nil
      end
    rescue
      @char_bitmap = nil
      @sprites["char"].bitmap = nil
    end
  end

  def update_character_frame
    return unless @char_bitmap
    dest = @sprites["char"].bitmap
    return unless dest
    src_x = @anim_frame * @cw
    src_y = 0
    dest.clear
    dest_rect = Rect.new(0, 0, @cw * SPRITE_SCALE, @ch * SPRITE_SCALE)
    src_rect = Rect.new(src_x, src_y, @cw, @ch)
    dest.stretch_blt(dest_rect, @char_bitmap, src_rect)
    @sprites["char"].x = PANEL_MARGIN + 110
    inner_height = Graphics.height - PANEL_TOP - FOOTER_HEIGHT - 120
    @sprites["char"].y = PANEL_TOP + 84 + ((inner_height - dest_rect.height) / 2)
  end

  def create_ui
    inner_x = PANEL_MARGIN + 20
    inner_w = Graphics.width - (PANEL_MARGIN * 2) - 40
    @sprites["title"] = Window_UnformattedTextPokemon.newWithSize(_INTL("Trocar Personagem"), 0, 4, Graphics.width, 48, @viewport)
    @sprites["title"].baseColor = Color.new(255, 220, 50)
    @sprites["title"].z = 20
    @sprites["name"] = Window_UnformattedTextPokemon.newWithSize("", inner_x, Graphics.height - FOOTER_HEIGHT - 6, inner_w, 48, @viewport)
    @sprites["name"].baseColor = Color.new(255, 255, 255)
    @sprites["name"].shadowColor = Color.new(0, 0, 0)
    @sprites["name"].z = 20
    @sprites["help"] = Window_UnformattedTextPokemon.newWithSize(_INTL("Esquerda/Direita: Navegar   C: Selecionar   X: Voltar"), inner_x, Graphics.height - FOOTER_HEIGHT + 26, inner_w, 48, @viewport)
    @sprites["help"].baseColor = Color.new(220, 230, 255)
    @sprites["help"].shadowColor = Color.new(0, 0, 0)
    @sprites["help"].z = 20
    @sprites["arrow_l"] = BitmapSprite.new(32, 32, @viewport)
    @sprites["arrow_l"].z = 20
    draw_arrow(@sprites["arrow_l"].bitmap, :left)
    @sprites["arrow_r"] = BitmapSprite.new(32, 32, @viewport)
    @sprites["arrow_r"].z = 20
    draw_arrow(@sprites["arrow_r"].bitmap, :right)
    update_ui
  end

  def draw_arrow(bmp, direction)
    color = Color.new(255, 255, 255, 220)
    if direction == :left
      8.times do |i|
        bmp.fill_rect(8 - i, 12 + i, 2, 1, color)
        bmp.fill_rect(8 - i, 20 - i, 2, 1, color)
      end
      bmp.fill_rect(0, 16, 16, 1, color)
    else
      8.times do |i|
        bmp.fill_rect(8 + i, 12 + i, 2, 1, color)
        bmp.fill_rect(8 + i, 20 - i, 2, 1, color)
      end
      bmp.fill_rect(8, 16, 16, 1, color)
    end
  end

  def update_ui
    name = @chars[@index]["label"].to_s
    counter = (@index + 1).to_s + "/" + @chars.length.to_s
    @sprites["name"].text = name + "  (" + counter + ")"
    char_x = @sprites["char"].x rescue (Graphics.width / 2)
    char_y = @sprites["char"].y rescue (Graphics.height / 2)
    char_w = @cw ? (@cw * SPRITE_SCALE) : 64
    char_h = @ch ? (@ch * SPRITE_SCALE) : 64
    char_cy = char_y + (char_h / 2) - 16
    @sprites["arrow_l"].x = char_x - 48
    @sprites["arrow_l"].y = char_cy
    @sprites["arrow_r"].x = char_x + char_w + 16
    @sprites["arrow_r"].y = char_cy
  end

  def update
    if @input_cooldown > 0
      @input_cooldown -= 1
      return
    end

    @anim_counter += 1
    if @anim_counter >= ANIM_SPEED
      @anim_counter = 0
      @anim_frame = (@anim_frame + 1) % 4
      update_character_frame
    end

    if Input.trigger?(Input::BACK)
      pbPlayCancelSE
      @exit = true
      return
    end

    if Input.trigger?(Input::LEFT)
      pbPlayCursorSE
      @index = (@index - 1) % @chars.length
      refresh_character
    end

    if Input.trigger?(Input::RIGHT)
      pbPlayCursorSE
      @index = (@index + 1) % @chars.length
      refresh_character
    end

    if Input.trigger?(Input::USE)
      pbPlayDecisionSE
      apply_character
      @exit = true
      return
    end
  end

  def refresh_character
    load_character_sprite
    load_trainer_image
    update_ui
    @anim_frame = 0
    @anim_counter = 0
  end

  def apply_character
    entry = @chars[@index]
    skin_name = entry["char_name"].to_s
    player_meta_id = entry["player_meta_id"]
    trainer_type = entry["trainer_type"]
    selected_char = skin_name
    if defined?($player) && $player
      if player_meta_id
        $player.character_ID = player_meta_id.to_i
        $player.multiplayer_skin = nil
        begin
          meta = GameData::PlayerMetadata.get(player_meta_id)
          trainer_type ||= meta&.trainer_type
          selected_char = meta&.walk_charset.to_s if meta
        rescue
        end
      else
        selected_char = AnilLanRework.charset_name_for_trainer_type(trainer_type) if trainer_type
        selected_char = skin_name if selected_char.to_s.empty?
        $game_player.character_name = selected_char if $game_player
        $player.multiplayer_skin = selected_char
      end
      $player.online_trainer_type = trainer_type if $player.respond_to?(:online_trainer_type=)
    else
      $game_player.character_name = skin_name if $game_player
    end
    $game_player.refresh_charset if $game_player && player_meta_id
    @current_skin = selected_char
    file = AnilLanRework::PLAYER_CFG
    rows = {}
    if File.exist?(file)
      File.readlines(file, encoding: "UTF-8").each do |line|
        parts = line.strip.split("=", 2)
        rows[parts[0].strip] = parts[1].to_s.strip if parts.size == 2
      end
    end
    rows["char"] = selected_char
    File.open(file, "wb") do |f|
      f.write(rows.map { |k, v| k + "=" + v + "\n" }.join.encode(Encoding::UTF_8))
    end
    AnilLanRework.log("character skin changed to " + selected_char.to_s)
  rescue => e
    AnilLanRework.log("apply_character error " + e.message)
  end

  def dispose
    pbDisposeSpriteHash(@sprites)
    @viewport.dispose
  end
end


# Patch global para garantir que os sprites do treinador (batalhas/ui)
# utilizem a skin multiplayer atual do jogador
module GameData
  class TrainerType
    class << self
      alias anil_rework_player_front_sprite_filename player_front_sprite_filename unless method_defined?(:anil_rework_player_front_sprite_filename)
      alias anil_rework_player_back_sprite_filename player_back_sprite_filename unless method_defined?(:anil_rework_player_back_sprite_filename)

      def player_front_sprite_filename(tr_type)
        if $player && $player.respond_to?(:multiplayer_skin) && $player.multiplayer_skin && !$player.multiplayer_skin.empty?
          sprite_name = AnilLanRework.trainer_sprite_name_for_character($player.multiplayer_skin)
          unless sprite_name.empty?
            ret = "Graphics/Trainers/" + sprite_name
            return ret if pbResolveBitmap(ret)
          end
        end
        anil_rework_player_front_sprite_filename(tr_type)
      end

      def player_back_sprite_filename(tr_type)
        if $player && $player.respond_to?(:multiplayer_skin) && $player.multiplayer_skin && !$player.multiplayer_skin.empty?
          sprite_name = AnilLanRework.trainer_sprite_name_for_character($player.multiplayer_skin, true)
          unless sprite_name.empty?
            ret = "Graphics/Trainers/" + sprite_name
            return ret if pbResolveBitmap(ret)
          end
        end
        anil_rework_player_back_sprite_filename(tr_type)
      end
    end
  end
end

class Trainer
  attr_accessor :multiplayer_skin
  attr_accessor :online_trainer_type
end

class Battle::Scene
  alias anil_rework_pbCreateTrainerFrontSprite pbCreateTrainerFrontSprite unless method_defined?(:anil_rework_pbCreateTrainerFrontSprite)
  def pbCreateTrainerFrontSprite(idxTrainer, trainerType, numTrainers = 1)
    # Check if the opponent trainer has a multiplayer skin
    trainer_obj = @battle.opponent[idxTrainer]
    if trainer_obj && trainer_obj.respond_to?(:multiplayer_skin) && trainer_obj.multiplayer_skin && !trainer_obj.multiplayer_skin.empty?
      sprite_name = AnilLanRework.trainer_sprite_name_for_character(trainer_obj.multiplayer_skin)
      trainerFile = "Graphics/Trainers/" + sprite_name
      if !sprite_name.empty? && pbResolveBitmap(trainerFile)
        spriteX, spriteY = Battle::Scene.pbTrainerPosition(1, idxTrainer, numTrainers)
        trainer = pbAddSprite("trainer_#{idxTrainer + 1}", spriteX, spriteY, trainerFile, @viewport)
        if trainer.bitmap
          trainer.z  = 7 + idxTrainer
          trainer.ox = trainer.src_rect.width / 2
          trainer.oy = trainer.bitmap.height
          return
        end
      end
    end
    anil_rework_pbCreateTrainerFrontSprite(idxTrainer, trainerType, numTrainers)
  end
end

class Sprite_Character < RPG::Sprite
  def refresh_graphic
    return if @tile_id == @character.tile_id &&
              @character_name == @character.character_name &&
              @character_hue == @character.character_hue &&
              @oldbushdepth == @character.bush_depth
    @tile_id        = @character.tile_id
    @character_name = @character.character_name
    @character_hue  = @character.character_hue
    @oldbushdepth   = @character.bush_depth
    @charbitmap&.dispose
    @charbitmap = nil
    @bushbitmap&.dispose
    @bushbitmap = nil
    if @tile_id >= 384
      @charbitmap = pbGetTileBitmap(@character.map.tileset_name, @tile_id,
                                    @character_hue, @character.width, @character.height)
      @charbitmapAnimated = false
      @spriteoffset = false
      @cw = Game_Map::TILE_WIDTH * @character.width
      @ch = Game_Map::TILE_HEIGHT * @character.height
      self.src_rect.set(0, 0, @cw, @ch)
      self.ox = @cw / 2
      self.oy = @ch
    elsif @character_name != ""
      # Monkey patch: Tentar carregar skin da pasta Graphics/Skins/ primeiro (skins multiplayer)
      skin_path = "Graphics/Skins/" + @character_name
      
      exists_png = File.exist?(skin_path + ".png") || File.exist?(skin_path + ".PNG")
      File.open("multiplayer_debug.txt", "a") { |f| f.puts("[#{Time.now.strftime("%H:%M:%S")}] MonkeyPatch Checking skin: #{skin_path} | exists_png: #{exists_png}") } rescue nil
      
      if exists_png
        @charbitmap = AnimatedBitmap.new(skin_path, @character_hue)
        RPG::Cache.retain("Graphics/Skins/", @character_name, @character_hue) if @character == $game_player
      elsif pbResolveBitmap(skin_path)
        @charbitmap = AnimatedBitmap.new(skin_path, @character_hue)
        RPG::Cache.retain("Graphics/Skins/", @character_name, @character_hue) if @character == $game_player
      else
        @charbitmap = AnimatedBitmap.new(
          "Graphics/Characters/" + @character_name, @character_hue
        )
        RPG::Cache.retain("Graphics/Characters/", @character_name, @character_hue) if @character == $game_player
      end
      @charbitmapAnimated = true
      @spriteoffset = @character_name[/offset/i]
      @cw = @charbitmap.width / 4
      @ch = @charbitmap.height / 4
      self.ox = @cw / 2
      self.oy = @ch
    else
      self.bitmap = nil
      @cw = 0
      @ch = 0
    end
    @character.sprite_size = [@cw, @ch]
  end
end

class Sprite_DynamicShadows < RPG::Sprite
  def update
    return if !@character || !@character.map
    if !@character.is_a?(Game_Event) && @character.transparent
      self.visible = false
      return
    end
    super
    if @tile_id != @character.tile_id ||
       @character_name != @character.character_name ||
       @character_hue != @character.character_hue
      @tile_id        = @character.tile_id
      @character_name = @character.character_name
      @character_hue  = @character.character_hue
      @chbitmap&.dispose
      if @tile_id >= 384
        @chbitmap = pbGetTileBitmap(@character.map.tileset_name,
                                    @tile_id, @character.character_hue)
        self.src_rect.set(0, 0, 32, 32)
        @ch = 32
        @cw = 32
        self.ox = 16
        self.oy = 32
      else
        # Monkey patch
        skin_path = "Graphics/Skins/" + @character.character_name
        if File.exist?(skin_path + ".png") || File.exist?(skin_path + ".PNG")
          @chbitmap = AnimatedBitmap.new(skin_path, @character.character_hue)
        elsif pbResolveBitmap(skin_path)
          @chbitmap = AnimatedBitmap.new(skin_path, @character.character_hue)
        else
          @chbitmap = AnimatedBitmap.new("Graphics/Characters/" + @character.character_name,
                                         @character.character_hue)
        end
        @cw = @chbitmap.width / 4
        @ch = @chbitmap.height / 4
        self.ox = @cw / 2
        self.oy = @ch
      end
    end
    this_x = @character.screen_x
    this_x = ((this_x - (Graphics.width / 2)) * TilemapRenderer::ZOOM_X) + (Graphics.width / 2) if TilemapRenderer::ZOOM_X != 1
    self.x = this_x
    this_y = @character.screen_y
    this_y = ((this_y - (Graphics.height / 2)) * TilemapRenderer::ZOOM_Y) + (Graphics.height / 2) if TilemapRenderer::ZOOM_Y != 1
    self.y = this_y - 2
    if @character.is_a?(Game_Player) || @character.is_a?(Game_Event) ||
       @character.is_a?(Game_Follower)
      self.z = 2
    else
      self.z = @character.screen_z(@ch) - 1
    end
    self.visible = @character.transparent ? false : true
    self.opacity = 255
    if @tile_id == 0
      sx = @character.pattern * @cw
      sy = ((@character.direction - 2) / 2) * @ch
      self.src_rect.set(sx, sy, @cw, @ch)
    end
    if @character.is_a?(Game_Event) && @character.name[/regulartone/i]
      self.tone.set(0, 0, 0, 0)
    else
      pbDayNightTint(self)
    end
    if !@character.is_a?(Game_Event)
      self.color = Color.new(0, 0, 0, 80)
    elsif @character.name[/dinamicshadow/i]
      self.color = Color.new(0, 0, 0, 80)
    else
      self.visible = false
    end
  end
end

#===============================================================================
# PvP Battle Fixes
# - Sincroniza texto de batalha entre os dois jogadores (evita desync de status/dano)
# - Remove ganho de XP em batalhas PvP
# - Remove ganho de dinheiro em batalhas PvP
# - Desativa menus de "Loja de Jogadores" e "Vender" no PC Storage durante PvP
#
# Cole este arquivo DEPOIS do arquivo principal do multiplayer (AnilLanRework).
#===============================================================================

# ==============================================================================
# 1. SINCRONIZAÇÃO DE TEXTO DE BATALHA
#    Garante que ambos os jogadores vejam cada mensagem ao mesmo tempo,
#    evitando que um jogador avance muito na batalha enquanto o outro ainda
#    está lendo texto anterior (causa de dessync de status/HP).
# ==============================================================================

if defined?(Battle) && defined?(Battle::Scene)
  class Battle::Scene
    # Overrides para sincronização e logs de batalha online
    alias anil_pvp_fix_pbUpdate pbUpdate unless method_defined?(:anil_pvp_fix_pbUpdate)
    alias anil_pvp_fix_pbDisposeSprites pbDisposeSprites unless method_defined?(:anil_pvp_fix_pbDisposeSprites)
    alias anil_pvp_fix_pbDisplayMessage pbDisplayMessage unless method_defined?(:anil_pvp_fix_pbDisplayMessage)
    alias anil_pvp_fix_pbDisplayPausedMessage pbDisplayPausedMessage unless method_defined?(:anil_pvp_fix_pbDisplayPausedMessage)
    alias anil_pvp_fix_pbWaitMessage pbWaitMessage unless method_defined?(:anil_pvp_fix_pbWaitMessage)
    alias anil_pvp_fix_pbStartBattle pbStartBattle unless method_defined?(:anil_pvp_fix_pbStartBattle)
    alias anil_pvp_fix_pbCommandMenuEx pbCommandMenuEx unless method_defined?(:anil_pvp_fix_pbCommandMenuEx)
    alias anil_pvp_fix_pbFightMenu pbFightMenu unless method_defined?(:anil_pvp_fix_pbFightMenu)
    alias anil_pvp_fix_pbChooseTarget pbChooseTarget unless method_defined?(:anil_pvp_fix_pbChooseTarget)
    alias anil_pvp_fix_pbLevelUp pbLevelUp unless method_defined?(:anil_pvp_fix_pbLevelUp)
    alias anil_pvp_fix_pbForgetMove pbForgetMove unless method_defined?(:anil_pvp_fix_pbForgetMove)
    alias anil_pvp_fix_pbDisplayConfirmMessage pbDisplayConfirmMessage unless method_defined?(:anil_pvp_fix_pbDisplayConfirmMessage)

    def anil_pvp_lan_sync?
      ctx = AnilLanRework::BattleSync.active_context rescue nil
      return false unless ctx && AnilLanRework.connected?
      # Só sincroniza se o contexto já estiver ligado a esta batalha
      return false if !ctx.respond_to?(:battle) || ctx.battle.nil?
      ctx.battle.equal?(@battle)
    rescue
      false
    end

    def anil_wait_overlay
      return @anil_wait_overlay if @anil_wait_overlay
      viewport = Viewport.new(0, 0, Graphics.width, Graphics.height)
      viewport.z = 99_999
      window = Window_UnformattedTextPokemon.newWithSize("", 0, 0, Graphics.width, 64, viewport)
      window.y = (Graphics.height - window.height) / 2
      window.visible = false
      @anil_wait_overlay = [viewport, window]
    rescue
      nil
    end

    def anil_show_wait_overlay(text)
      overlay = anil_wait_overlay
      return unless overlay
      viewport, window = overlay
      return unless viewport && window
      new_text = text.to_s
      return if new_text.empty?
      window.text = new_text if window.text.to_s != new_text
      window.y = (Graphics.height - window.height) / 2
      viewport.visible = true if viewport.respond_to?(:visible=)
      window.visible = true
    rescue
      nil
    end

    def anil_hide_wait_overlay
      return unless @anil_wait_overlay
      viewport, window = @anil_wait_overlay
      window.text = "" rescue nil
      window.visible = false rescue nil
      viewport.visible = false if viewport && viewport.respond_to?(:visible=)
    end

    def anil_wait_overlay_needed?
      return false unless anil_pvp_lan_sync?
      return false if (AnilLanRework::BattleSync.local_manual_lock? rescue false)
      return false unless (AnilLanRework::BattleSync.remote_manual_lock? rescue false)
      message_window = @sprites["messageWindow"] rescue nil
      message_text = message_window&.text.to_s.gsub(/\001/, "").strip
      return false if message_window && message_window.visible && !message_text.empty?
      true
    rescue
      false
    end

    def anil_wait_for_remote_manual_unlock(waiting_text = nil)
      return false unless anil_pvp_lan_sync?
      return false if (AnilLanRework::BattleSync.local_manual_lock? rescue false)
      return false unless (AnilLanRework::BattleSync.remote_manual_lock? rescue false)
      waited = false
      loop do
        break unless (AnilLanRework::BattleSync.remote_manual_lock? rescue false)
        waited = true
        wait_text = waiting_text || (AnilLanRework::BattleSync.manual_wait_text rescue "Aguardando parceiro...")
        AnilLanRework::BattleSync.wait_for_remote_manual_lock(wait_text, AnilLanRework::TURN_TIMEOUT) rescue nil
        AnilLanRework::BattleSync.pump_network rescue nil
        break unless AnilLanRework.connected?
      end
      waited
    rescue
      false
    end

    def pbUpdate(cw = nil)
      result = anil_pvp_fix_pbUpdate(cw)
      if anil_wait_overlay_needed?
        wait_text = AnilLanRework::BattleSync.manual_wait_text rescue "Aguardando parceiro..."
        anil_show_wait_overlay(wait_text)
      else
        anil_hide_wait_overlay
      end
      result
    end

    def pbCommandMenuEx(idxBattler, texts, mode = 0)
      pbShowWindow(COMMAND_BOX)
      cw = @sprites["commandWindow"]
      cw.setTexts(texts)
      cw.setIndexAndMode(@lastCmd[idxBattler], mode)
      pbSelectBattler(idxBattler)
      ret = -1
      loop do
        anil_wait_for_remote_manual_unlock
        oldIndex = cw.index
        pbUpdate(cw)
        if Input.trigger?(Input::LEFT)
          cw.index -= 1 if (cw.index & 1) == 1
        elsif Input.trigger?(Input::RIGHT)
          cw.index += 1 if (cw.index & 1) == 0
        elsif Input.trigger?(Input::UP)
          cw.index -= 2 if (cw.index & 2) == 2
        elsif Input.trigger?(Input::DOWN)
          cw.index += 2 if (cw.index & 2) == 0
        end
        pbPlayCursorSE if cw.index != oldIndex
        if Input.trigger?(Input::USE)
          pbPlayDecisionSE
          ret = cw.index
          @lastCmd[idxBattler] = ret
          break
        elsif Input.trigger?(Input::BACK) && mode == 1
          pbPlayCancelSE
          break
        elsif Input.trigger?(Input::F9) && $DEBUG
          pbPlayDecisionSE
          ret = -2
          break
        end
      end
      ret
    end

    def pbFightMenu(idxBattler, megaEvoPossible = false)
      battler = @battle.battlers[idxBattler]
      cw = @sprites["fightWindow"]
      cw.battler = battler
      moveIndex = 0
      if battler.moves[@lastMove[idxBattler]]&.id
        moveIndex = @lastMove[idxBattler]
      end
      cw.shiftMode = (@battle.pbCanShift?(idxBattler)) ? 1 : 0
      cw.setIndexAndMode(moveIndex, (megaEvoPossible) ? 1 : 0)
      needFullRefresh = true
      needRefresh = false
      loop do
        if needFullRefresh
          pbShowWindow(FIGHT_BOX)
          pbSelectBattler(idxBattler)
          needFullRefresh = false
        end
        if needRefresh
          if megaEvoPossible
            newMode = (@battle.pbRegisteredMegaEvolution?(idxBattler)) ? 2 : 1
            cw.mode = newMode if newMode != cw.mode
          end
          needRefresh = false
        end
        if anil_wait_for_remote_manual_unlock
          needFullRefresh = true
          next
        end
        oldIndex = cw.index
        pbUpdate(cw)
        if Input.trigger?(Input::LEFT)
          cw.index -= 1 if (cw.index & 1) == 1
        elsif Input.trigger?(Input::RIGHT)
          cw.index += 1 if battler.moves[cw.index + 1]&.id && (cw.index & 1) == 0
        elsif Input.trigger?(Input::UP)
          cw.index -= 2 if (cw.index & 2) == 2
        elsif Input.trigger?(Input::DOWN)
          cw.index += 2 if battler.moves[cw.index + 2]&.id && (cw.index & 2) == 0
        end
        pbPlayCursorSE if cw.index != oldIndex
        if Input.trigger?(Input::USE)
          pbPlayDecisionSE
          break if yield cw.index
          needFullRefresh = true
          needRefresh = true
        elsif Input.trigger?(Input::BACK)
          pbPlayCancelSE
          break if yield -1
          needRefresh = true
        elsif Input.trigger?(Input::ACTION)
          if megaEvoPossible
            pbPlayDecisionSE
            break if yield -2
            needRefresh = true
          end
        elsif Input.trigger?(Input::SPECIAL)
          if cw.shiftMode > 0
            pbPlayDecisionSE
            break if yield -3
            needRefresh = true
          end
        end
      end
      @lastMove[idxBattler] = cw.index
    end

    def pbDisposeSprites
      anil_hide_wait_overlay
      if @anil_wait_overlay
        viewport, window = @anil_wait_overlay
        window.dispose rescue nil
        viewport.dispose rescue nil
        @anil_wait_overlay = nil
      end
      anil_pvp_fix_pbDisposeSprites
    end

    def anil_pvp_message_tick(cw = nil)
      AnilLanRework::BattleSync.pump_network rescue nil
      AnilLanRework::BattleSync.wait_for_remote_manual_lock("Aguardando parceiro...") rescue nil
      AnilLanRework::BattleSync.flush_remote_party_refresh rescue nil
      AnilLanRework::BattleSync.flush_remote_status_events rescue nil
      pbUpdate(cw)
    end

    def pbWaitMessage
      return anil_pvp_fix_pbWaitMessage unless anil_pvp_lan_sync?
      return unless @briefMessage
      pbShowWindow(MESSAGE_BOX)
      cw = @sprites["messageWindow"]
      timer_start = System.uptime
      while System.uptime - timer_start < AnilLanRework::LAN_BRIEF_MESSAGE_PAUSE
        anil_pvp_message_tick(cw)
      end

      # Sincroniza que terminou a mensagem breve
      ctx = AnilLanRework::BattleSync.active_context
      if defined?(@briefMessageStep) && @briefMessageStep.to_i > 0 && ctx && ctx.mode == :coop
        AnilLanRework::BattleSync.sync_text_display_state(@briefMessageStep, "done", "brief_message")
      end

      cw.text    = ""
      cw.visible = false
      @briefMessage = false
      @briefMessageStep = 0
    end

    def pbDisplayMessage(msg, brief = false)
      return anil_pvp_fix_pbDisplayMessage(msg, brief) unless anil_pvp_lan_sync?
      AnilLanRework::BattleSync.wait_for_remote_manual_lock("Aguardando parceiro...") rescue nil

      # Sincroniza passo de texto: bloqueia quem está à frente
      msg = AnilLanRework::BattleSync.sync_message_step(msg) rescue msg
      if msg == :__anil_skip_local_message__
        yield if block_given?
        return
      end
      ctx = AnilLanRework::BattleSync.active_context
      local_step = ctx ? ctx.local_text_step.to_i : 0

      # Detecta se é mensagem manual (level up / novo golpe)
      is_manual = AnilLanRework::BattleSync.anil_is_manual_message?(msg)
      protected_manual = AnilLanRework::BattleSync.local_manual_lock? rescue false

      pbWaitMessage
      pbShowWindow(MESSAGE_BOX)
      cw = @sprites["messageWindow"]
      old_letter = cw.letterbyletter
      cw.letterbyletter = is_manual # Mantém animação se for manual
      cw.setText(msg)
      PBDebug.log_message(msg)
      yield if block_given?

      # Sincroniza que a mensagem foi exibida (mostrada)
      if local_step > 0 && ctx && ctx.mode == :coop
        AnilLanRework::BattleSync.sync_text_display_state(local_step, "shown", "message")
      end

      if brief
        @briefMessage = true
        @briefMessageStep = local_step
        return
      end

      if is_manual
        # Espera C ou B para passar (mas sincronizado)
        loop do
          anil_pvp_message_tick(cw)
          if !protected_manual && local_step > 0 &&
             AnilLanRework::BattleSync.remote_text_state_synced?(local_step, "done")
            break
          end
          if !cw.busy?
            break if Input.trigger?(Input::USE) || Input.trigger?(Input::BACK)
          end
        end
      else
        # Avanço automático (timer) - NÃO checa Input::C para passar
        timer_start = System.uptime
        while System.uptime - timer_start < AnilLanRework::LAN_MESSAGE_PAUSE
          anil_pvp_message_tick(cw)
          break if local_step > 0 &&
                   AnilLanRework::BattleSync.remote_text_state_synced?(local_step, "done")
        end
      end

      # Sincroniza que terminou a mensagem
      if local_step > 0 && ctx && ctx.mode == :coop
        AnilLanRework::BattleSync.sync_text_display_state(local_step, "done", "message")
      end

      cw.text    = ""
      cw.visible = false
      AnilLanRework::BattleSync.wait_for_remote_manual_lock("Aguardando parceiro...") rescue nil
    ensure
      cw.letterbyletter = old_letter if defined?(cw) && cw
    end

    def pbDisplayPausedMessage(msg)
      return anil_pvp_fix_pbDisplayPausedMessage(msg) unless anil_pvp_lan_sync?
      AnilLanRework::BattleSync.wait_for_remote_manual_lock("Aguardando parceiro...") rescue nil

      # Sincroniza passo de texto: bloqueia quem está à frente
      msg = AnilLanRework::BattleSync.sync_message_step(msg) rescue msg
      if msg == :__anil_skip_local_message__
        yield if block_given?
        return
      end
      ctx = AnilLanRework::BattleSync.active_context
      local_step = ctx ? ctx.local_text_step.to_i : 0

      # Detecta se é mensagem manual
      is_manual = AnilLanRework::BattleSync.anil_is_manual_message?(msg)
      protected_manual = AnilLanRework::BattleSync.local_manual_lock? rescue false

      pbWaitMessage
      pbShowWindow(MESSAGE_BOX)
      cw = @sprites["messageWindow"]
      old_letter = cw.letterbyletter
      cw.letterbyletter = is_manual
      cw.text = msg + "\1"
      PBDebug.log_message(msg)
      yield if block_given?

      # Sincroniza que a mensagem foi exibida (mostrada)
      if local_step > 0 && ctx && ctx.mode == :coop
        AnilLanRework::BattleSync.sync_text_display_state(local_step, "shown", "paused_message")
      end

      if is_manual
        loop do
          anil_pvp_message_tick(cw)
          if !protected_manual && local_step > 0 &&
             AnilLanRework::BattleSync.remote_text_state_synced?(local_step, "done")
            break
          end
          if !cw.busy?
            break if Input.trigger?(Input::USE) || Input.trigger?(Input::BACK)
          end
        end
      else
        timer_start = System.uptime
        while System.uptime - timer_start < AnilLanRework::LAN_PAUSED_MESSAGE_PAUSE
          anil_pvp_message_tick(cw)
          break if local_step > 0 &&
                   AnilLanRework::BattleSync.remote_text_state_synced?(local_step, "done")
        end
      end

      # Sincroniza que terminou a mensagem
      if local_step > 0 && ctx && ctx.mode == :coop
        AnilLanRework::BattleSync.sync_text_display_state(local_step, "done", "paused_message")
      end

      cw.text    = ""
      cw.visible = false
      AnilLanRework::BattleSync.wait_for_remote_manual_lock("Aguardando parceiro...") rescue nil
    ensure
      cw.letterbyletter = old_letter if defined?(cw) && cw
    end

    def pbStartBattle(*args)
      ctx = AnilLanRework::BattleSync.active_context rescue nil
      AnilLanRework.log("battle scene start battle_id=#{ctx&.battle_id}") if anil_pvp_lan_sync?
      result = anil_pvp_fix_pbStartBattle(*args)
      AnilLanRework.log("battle scene start done battle_id=#{ctx&.battle_id}") if anil_pvp_lan_sync?
      result
    end

    def pbLevelUp(*args)
      return anil_pvp_fix_pbLevelUp(*args) unless anil_pvp_lan_sync?
      AnilLanRework::BattleSync.with_manual_lock("level_up") do
        anil_pvp_fix_pbLevelUp(*args)
      end
    end

    def pbForgetMove(*args)
      return anil_pvp_fix_pbForgetMove(*args) unless anil_pvp_lan_sync?
      AnilLanRework::BattleSync.with_manual_lock("learn_move") do
        anil_pvp_fix_pbForgetMove(*args)
      end
    end

    def pbDisplayConfirmMessage(msg)
      return anil_pvp_fix_pbDisplayConfirmMessage(msg) unless anil_pvp_lan_sync?
      AnilLanRework::BattleSync.with_manual_lock("confirm_message") do
        anil_pvp_fix_pbDisplayConfirmMessage(msg)
      end
    end

    def pbChooseTarget(idxBattler, target_data, visibleSprites = nil)
      if anil_pvp_lan_sync?
        ctx = AnilLanRework::BattleSync.active_context
        AnilLanRework.log("battle scene choose_target battle_id=#{ctx&.battle_id} battler=#{idxBattler}")
      end
      anil_pvp_fix_pbChooseTarget(idxBattler, target_data, visibleSprites)
    end
  end
end

# ==============================================================================
# 2. SEM GANHO DE XP EM PvP
#    Evita que o jogo calcule e distribua XP durante batalhas PvP online.
#    Em PvP, derrotar o Pokémon do oponente não deve dar experiência.
# ==============================================================================

if defined?(Battle)
  class Battle
    alias anil_pvp_fix_pbGainExp pbGainExp unless method_defined?(:anil_pvp_fix_pbGainExp)

    def pbGainExp
      ctx = AnilLanRework::BattleSync.active_context rescue nil
      if ctx && ctx.mode == :pvp
        AnilLanRework.log("pvp: XP gain skipped battle_id=#{ctx.battle_id}")
        return
      end

      # Registro de níveis iniciais
      old_lvls = $player.party.map { |p| p.level } if ctx && ctx.mode == :coop

      anil_pvp_fix_pbGainExp

      if ctx && ctx.mode == :coop
        new_lvls = $player.party.map { |p| p.level }
        if old_lvls != new_lvls
          AnilLanRework.log("coop: Level up detected, forcing party sync")
          AnilLanRework::BattleSync.queue_outbound_party_sync
        end
        # Sincronização final da fase de XP (passo virtual alto)
        AnilLanRework::BattleSync.sync_text_display_state(99999, "done", "exp_gain", false) rescue nil
      end
    end

    # pbGainExpOne já era sobreescrito pelo multiplayer para sync de party.
    # Aqui garantimos que ele também pule em PvP.
    alias anil_pvp_fix_pbGainExpOne pbGainExpOne unless method_defined?(:anil_pvp_fix_pbGainExpOne)

    def pbGainExpOne(idxParty, defeatedBattler, numPartic, expShare, expAll, showMessages = true)
      ctx = AnilLanRework::BattleSync.active_context rescue nil
      if ctx && ctx.mode == :pvp
        return nil
      end
      anil_pvp_fix_pbGainExpOne(idxParty, defeatedBattler, numPartic, expShare, expAll, showMessages)
    end
  end
end

# ==============================================================================
# 3. SEM GANHO DE DINHEIRO EM PvP
#    Impede que o jogador ganhe dinheiro ao vencer uma batalha PvP online.
#    pbEndOfBattle retorna o resultado; o dinheiro é concedido internamente
#    por pbGainMoney / pbGainMoneyFromBattle.
# ==============================================================================

if defined?(Battle)
  class Battle
    # Intercepta o método que concede dinheiro após a batalha.
    # O método exato pode variar por versão do Essentials; cobrimos os nomes comuns.

    %i[pbGainMoney pbGainMoneyFromBattle pbReceiveMoney].each do |method_name|
      if method_defined?(method_name) && !method_defined?(:"anil_pvp_fix_#{method_name}")
        alias_method :"anil_pvp_fix_#{method_name}", method_name
        define_method(method_name) do |*args, **kwargs, &block|
          ctx = AnilLanRework::BattleSync.active_context rescue nil
          if ctx && ctx.mode == :pvp
            AnilLanRework.log("pvp: money gain skipped (#{method_name}) battle_id=#{ctx.battle_id}")
            return
          end
          send(:"anil_pvp_fix_#{method_name}", *args, **kwargs, &block)
        end
      end
    end

    # Fallback: sobrescreve pbEndOfBattle para remover prêmio em dinheiro.
    # Fazemos isso restaurando o dinheiro ao valor anterior após a batalha PvP.
    alias anil_pvp_fix_money_pbEndOfBattle pbEndOfBattle unless method_defined?(:anil_pvp_fix_money_pbEndOfBattle)

    def pbEndOfBattle(*args)
      ctx = AnilLanRework::BattleSync.active_context rescue nil
      money_before = (defined?($player) && $player ? $player.money.to_i : 0) if ctx && ctx.mode == :pvp

      result = anil_pvp_fix_money_pbEndOfBattle(*args)

      if ctx && ctx.mode == :pvp && defined?($player) && $player
        if $player.money.to_i > money_before.to_i
          AnilLanRework.log("pvp: money gain reverted battle_id=#{ctx.battle_id} before=#{money_before} after=#{$player.money}")
          $player.money = money_before
        end
      end

      result
    end
  end
end

# ==============================================================================
# 4. DESATIVA MENUS DE "LOJA DE JOGADORES" E "VENDER" NO PC STORAGE
#    Durante uma sessão PvP (ou simplesmente: enquanto o multiplayer estiver
#    ativo) ocultamos as opções de mercado de jogadores para evitar
#    inconsistências de estado.
# ==============================================================================

# 4a. Menu do PC (Computador) — remove "Loja de Jogadores"
if defined?(MenuHandlers)
  # Substituímos o handler registrado pelo arquivo principal para verificar
  # se uma batalha PvP está ativa antes de abrir o mercado.
  MenuHandlers.add(:pc_menu, :anil_online_market_buy, {
    "name"  => proc { next _INTL("Loja de Jogadores") },
    "order" => 15,
    "condition" => proc {
      # Mostra apenas se conectado E não em batalha PvP
      next false unless AnilLanRework.enabled? && AnilLanRework.connected?
      ctx = AnilLanRework::BattleSync.active_context rescue nil
      next false if ctx && ctx.mode == :pvp
      next true
    },
    "effect" => proc { |_menu|
      AnilLanRework::PlayerMarket.open_pc_buy_menu
      next false
    }
  })
end

# 4b. PC Storage — remove opção "Vender" do menu de comandos por Pokémon
if defined?(PokemonStorageScreen)
  class PokemonStorageScreen
    alias anil_pvp_fix_organise_commands organise_commands unless method_defined?(:anil_pvp_fix_organise_commands)

    def organise_commands(selected, pokemon)
      # Desabilita mercado online se em batalha PvP ou sem conexão
      ctx = AnilLanRework::BattleSync.active_context rescue nil
      pvp_active = ctx && ctx.mode == :pvp
      market_available = AnilLanRework.enabled? && AnilLanRework.connected? && !pvp_active

      commands     = []
      cmdMove      = -1
      cmdSummary   = -1
      cmdWithdraw  = -1
      cmdItem      = -1
      cmdMark      = -1
      cmdPokedex   = -1
      cmdRelease   = -1
      cmdSellOnline = -1
      cmdDebug     = -1

      heldpoke = pbHeldPokemon
      if heldpoke
        helptext = _INTL("Selecionaste {1}.", heldpoke.name)
        commands[cmdMove = commands.length] = (pokemon) ? _INTL("Trocar") : _INTL("Colocar")
      elsif pokemon
        helptext = _INTL("Selecionaste {1}.", pokemon.name)
        commands[cmdMove = commands.length] = _INTL("Mover")
      elsif @heldpkmn
        helptext = _INTL("Selecionaste {1}.", @heldpkmn.name)
      else
        helptext = _INTL("Nenhum Pokemon selecionado.")
      end

      commands[cmdSummary  = commands.length] = _INTL("Resumo")
      commands[cmdWithdraw = commands.length] = (selected[0] == -1) ? _INTL("Guardar") : _INTL("Retirar")
      commands[cmdItem     = commands.length] = _INTL("Objeto")
      commands[cmdMark     = commands.length] = _INTL("Marcas")
      commands[cmdPokedex  = commands.length] = _INTL("Pokédex")

      if pokemon && market_available
        commands[cmdSellOnline = commands.length] = _INTL("Vender")
      end

      commands[cmdRelease = commands.length] = _INTL("Liberar")
      commands[cmdDebug   = commands.length] = _INTL("Debug") if $DEBUG
      commands[commands.length]              = _INTL("Cancelar")

      command = pbShowCommands(helptext, commands)

      if cmdMove >= 0 && command == cmdMove
        if @heldpkmn
          (pokemon) ? pbSwap(selected) : pbPlace(selected)
        else
          pbHold(selected)
        end
      elsif cmdSummary >= 0 && command == cmdSummary
        pbSummary(selected, @heldpkmn)
      elsif cmdWithdraw >= 0 && command == cmdWithdraw
        (selected[0] == -1) ? pbStore(selected, @heldpkmn) : pbWithdraw(selected, @heldpkmn)
      elsif cmdItem >= 0 && command == cmdItem
        pbItem(selected, @heldpkmn)
      elsif cmdMark >= 0 && command == cmdMark
        pbMark(selected, @heldpkmn)
      elsif cmdPokedex >= 0 && command == cmdPokedex
        openPokedexOnPokemon(pokemon.species, pokemon.gender, pokemon.form) if pokemon
        openPokedexOnPokemon(@heldpkmn.species, @heldpkmn.gender, @heldpkmn.form) if !pokemon && @heldpkmn
      elsif cmdSellOnline >= 0 && command == cmdSellOnline
        AnilLanRework::PlayerMarket.sell_storage_selected(self, selected, pokemon)
      elsif cmdRelease >= 0 && command == cmdRelease
        pbRelease(selected, @heldpkmn)
      elsif cmdDebug >= 0 && command == cmdDebug
        pbPokemonDebug((@heldpkmn) ? @heldpkmn : pokemon, selected, heldpoke)
      end
    end
  end
end

# 4c. NPC de loja (pbPokemonMart) — remove opção "Loja de Jogadores" em PvP
if defined?(pbPokemonMart) && !defined?(anil_pvp_fix_original_pbPokemonMart)
  alias anil_pvp_fix_original_pbPokemonMart pbPokemonMart

  def pbPokemonMart(stock, speech = nil, cantsell = false)
    ctx = AnilLanRework::BattleSync.active_context rescue nil
    pvp_active  = ctx && ctx.mode == :pvp
    market_live = AnilLanRework.enabled? && AnilLanRework.connected? && !pvp_active

    # Se não há sessão online ativa ou está em PvP, usa loja normal diretamente
    return anil_pvp_fix_original_pbPokemonMart(stock, speech, cantsell) unless market_live

    loop do
      shop_type = pbMessage(
        speech || _INTL("Bem-vindo! O que deseja fazer?"),
        [_INTL("Loja Normal"), _INTL("Loja de Jogadores"), _INTL("Sair")],
        3
      )
      case shop_type
      when 0
        normal_commands = [_INTL("Comprar")]
        normal_commands << _INTL("Vender") unless cantsell
        normal_commands << _INTL("Cancelar")
        normal_choice = pbMessage(_INTL("Loja Normal"), normal_commands, normal_commands.length)
        if normal_choice == 0
          scene  = PokemonMart_Scene.new
          screen = PokemonMartScreen.new(scene, stock)
          screen.pbBuyScreen
        elsif !cantsell && normal_choice == 1
          scene  = PokemonMart_Scene.new
          screen = PokemonMartScreen.new(scene, stock)
          screen.pbSellScreen
        end
      when 1
        player_choice = pbMessage(
          _INTL("Loja de Jogadores"),
          [_INTL("Comprar"), _INTL("Vender"), _INTL("Cancelar")],
          3
        )
        case player_choice
        when 0 then AnilLanRework::PlayerMarket.open_item_buy_menu
        when 1 then AnilLanRework::PlayerMarket.open_item_sell_menu
        end
      else
        pbMessage(_INTL("Volte sempre!"))
        break
      end
    end
  end
end
