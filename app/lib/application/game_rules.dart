import '../api.dart';
import 'observable.dart';

/// 副本的玩法设置：导演和角色状态等开关，存在副本（作品）级的游戏引擎配置
/// 里。故事线默认跟着副本走；在故事线里单独改过的项以故事线为准。
class GameRules {
  /// 故事导演：按事件和节奏安排剧情。
  final bool director;

  /// 独立导演：导演单独调用一次模型，角色看不到导演的安排。约多一倍用量。
  final bool directorAgent;

  /// 角色状态：模型每轮更新每个角色的状态字段，幕后"角色心事"里能看到。
  final bool actorState;
  final bool choices;
  final bool diceCheck;
  final bool monologue;

  const GameRules({
    this.director = false,
    this.directorAgent = false,
    this.actorState = false,
    this.choices = false,
    this.diceCheck = false,
    this.monologue = false,
  });

  factory GameRules.fromConfig(Map<String, dynamic> config) {
    final director = config['director'];
    return GameRules(
      director: director is Map && director['enabled'] == true,
      directorAgent: config['director_agent_enabled'] == true,
      actorState: config['actor_state_enabled'] == true,
      choices: config['choices_enabled'] == true,
      diceCheck: config['dice_check_enabled'] == true,
      monologue: config['monologue_enabled'] == true,
    );
  }

  GameRules copyWith({
    bool? director,
    bool? directorAgent,
    bool? actorState,
    bool? choices,
    bool? diceCheck,
    bool? monologue,
  }) =>
      GameRules(
        director: director ?? this.director,
        directorAgent: directorAgent ?? this.directorAgent,
        actorState: actorState ?? this.actorState,
        choices: choices ?? this.choices,
        diceCheck: diceCheck ?? this.diceCheck,
        monologue: monologue ?? this.monologue,
      );

  @override
  bool operator ==(Object other) =>
      other is GameRules &&
      other.director == director &&
      other.directorAgent == directorAgent &&
      other.actorState == actorState &&
      other.choices == choices &&
      other.diceCheck == diceCheck &&
      other.monologue == monologue;

  @override
  int get hashCode => Object.hash(
      director, directorAgent, actorState, choices, diceCheck, monologue);
}

/// Configuration keys [GameRules] covers; a story line that overrides one
/// of them does not follow the 副本 for it.
const gameRuleKeys = {
  'director',
  'director_agent_enabled',
  'actor_state_enabled',
  'choices_enabled',
  'dice_check_enabled',
  'monologue_enabled',
};

/// Loads and saves one 副本's [GameRules].
class GameRulesController extends ObservableState {
  final ApiClient api;
  final String gameId;

  GameRulesController({required this.api, required this.gameId});

  GameRules? rules;

  /// Story lines with their own value for at least one rule.
  int overriddenStoryLines = 0;
  bool loading = false, busy = false;
  String? loadError;
  bool _disposed = false;

  Future<void> load() async {
    if (_disposed) return;
    loading = true;
    loadError = null;
    notifyListeners();
    try {
      final config = await api.getNovelGameEngineConfig(gameId);
      final lines = await api.listNovelSessions(gameId);
      var overridden = 0;
      for (final line in lines) {
        final layers = await api.getGameEngineConfigLayers(line.id);
        final overrides = layers['overrides'];
        if (overrides is Map && overrides.keys.any(gameRuleKeys.contains)) {
          overridden++;
        }
      }
      if (_disposed) return;
      rules = GameRules.fromConfig(config);
      overriddenStoryLines = overridden;
    } catch (error) {
      loadError = error.toString();
    } finally {
      loading = false;
      notifyListeners();
    }
  }

  /// Saves [next] on the 副本. The director keeps its events and packs.
  Future<void> save(GameRules next) async {
    if (_disposed || busy) throw StateError('玩法设置正忙');
    busy = true;
    notifyListeners();
    try {
      final current = await api.getNovelGameEngineConfig(gameId);
      final director = current['director'] is Map
          ? Map<String, dynamic>.from(current['director'] as Map)
          : <String, dynamic>{};
      director['enabled'] = next.director;
      await api.updateNovelGameEngineConfig(gameId, {
        'director': director,
        'director_agent_enabled': next.directorAgent,
        'actor_state_enabled': next.actorState,
        'choices_enabled': next.choices,
        'dice_check_enabled': next.diceCheck,
        'monologue_enabled': next.monologue,
      });
      rules = GameRules.fromConfig(await api.getNovelGameEngineConfig(gameId));
    } finally {
      busy = false;
      notifyListeners();
    }
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}
