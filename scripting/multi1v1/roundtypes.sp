#define ROUNDS_DESCRIPTION \
  "When these rounds are played: off, optional (both players allow them) or always"

/**
 * Roundtype runtime registration/selection code.
 */

public void LoadRoundTypes() {
  g_InOnRoundsAddedCallback = true;
  Multi1v1_ClearRoundTypes();
  Multi1v1_AddStandardRounds();
  AddCustomRounds();
  Call_StartForward(g_hOnRoundTypesAdded);
  Call_Finish();
  g_InOnRoundsAddedCallback = false;

  for (int i = 0; i < g_numRoundTypes; i++) {
    char cookieName[128];
    Format(cookieName, sizeof(cookieName), "multi1v1_allow%s", g_RoundTypeNames[i]);
    delete g_AllowedRoundTypeCookies[i];
    g_AllowedRoundTypeCookies[i] =
        RegClientCookie(cookieName, "multi1v1 cookie", CookieAccess_Protected);
  }

  UpdateRoundTypeSettings();
  DB_AddRatingColumns();

  for (int i = 1; i <= MaxClients; i++) {
    g_FetchedPlayerInfo[i] = false;
    if (IsPlayer(i) && AreClientCookiesCached(i)) {
      UpdatePreferencesOnCookies(i);
    }
  }
}

/**
 * Applies the settings that say which of the standard rounds are played.
 */
public void UpdateRoundTypeSettings() {
  ApplyRoundsSetting("rifle", g_RifleRoundsCvar);
  ApplyRoundsSetting("pistol", g_PistolRoundsCvar);
  ApplyRoundsSetting("awp", g_AwpRoundsCvar);
  ApplyRoundsSetting("scout", g_ScoutRoundsCvar);

  // Two players must always have a round that they both allow.
  for (int i = 0; i < g_numRoundTypes; i++) {
    if (g_RoundTypeEnabled[i] && !g_RoundTypeOptional[i]) {
      return;
    }
  }

  int fallback = FirstRoundType();
  g_RoundTypeEnabled[fallback] = true;
  g_RoundTypeOptional[fallback] = false;
}

static void ApplyRoundsSetting(const char[] name, ConVar cvar) {
  int roundType = Multi1v1_GetRoundTypeIndex(name);
  if (roundType < 0) {
    return;
  }

  char value[16];
  cvar.GetString(value, sizeof(value));
  g_RoundTypeOptional[roundType] = StrEqual(value, "optional", false);
  g_RoundTypeEnabled[roundType] = g_RoundTypeOptional[roundType] || StrEqual(value, "always", false);
}

static int FirstRoundType() {
  for (int i = 0; i < g_numRoundTypes; i++) {
    if (g_RoundTypeEnabled[i]) {
      return i;
    }
  }
  return 0;
}

/**
 * Returns a round type appropriate for a given pair of players.
 * This function is *NOT* pure since it uses randomness
 * to select a round type in some situations.
 */
public int GetRoundType(int arena, int client1, int client2) {
  if (g_numRoundTypes == 0) {
    ThrowError("No round types are registered");
    return -1;
  }

  if (!IsPlayer(client1) || !IsPlayer(client2)) {
    return FirstRoundType();
  }

  ArrayList types = new ArrayList();
  for (int roundType = 0; roundType < g_numRoundTypes; roundType++) {
    if (!g_RoundTypeEnabled[roundType])
      continue;

    if (!g_RoundTypeOptional[roundType]) {
      AddRounds(types, client1, client2, roundType);
    } else {
      AddRounds_CheckAllowed(types, client1, client2, roundType);
    }
  }

  int choice = FirstRoundType();
  if (GetArraySize(types) > 0) {
    int index = GetArrayRandomIndex(types);
    choice = GetArrayCell(types, index);
  }
  delete types;

  Call_StartForward(g_hOnRoundTypeDecided);
  Call_PushCell(arena);
  Call_PushCell(client1);
  Call_PushCell(client2);
  Call_PushCellRef(choice);
  Call_Finish();

  return choice;
}

static void AddRounds(ArrayList types, int client1, int client2, int roundType) {
  int weight = 1;

  int prefWeight = g_PreferenceWeightCvar.IntValue;
  if (g_Preference[client1] == roundType)
    weight += prefWeight;
  if (g_Preference[client2] == roundType)
    weight += prefWeight;

  PushArrayCellReplicated(types, roundType, weight);
}

static void AddRounds_CheckAllowed(ArrayList types, int client1, int client2, int roundType) {
  if (g_AllowedRoundTypes[client1][roundType] && g_AllowedRoundTypes[client2][roundType]) {
    AddRounds(types, client1, client2, roundType);
  }
}

public int AddRoundType(Handle pluginSource, const char[] displayName, const char[] internalName,
                 Function weaponHandler, bool optional, bool ranked,
                 const char[] ratingFieldName, bool enabled) {
  if (g_numRoundTypes >= MAX_ROUND_TYPES) {
    LogError("Tried to add new round when %d round types already added", MAX_ROUND_TYPES);
    return -1;
  }

  g_RoundTypeSourcePlugin[g_numRoundTypes] = pluginSource;
  strcopy(g_RoundTypeDisplayNames[g_numRoundTypes], ROUND_TYPE_NAME_LENGTH, displayName);
  String_ToLower(internalName, g_RoundTypeNames[g_numRoundTypes], ROUND_TYPE_NAME_LENGTH);
  g_RoundTypeWeaponHandlers[g_numRoundTypes] = weaponHandler;
  g_RoundTypeOptional[g_numRoundTypes] = optional;
  g_RoundTypeRanked[g_numRoundTypes] = ranked;
  strcopy(g_RoundTypeFieldNames[g_numRoundTypes], ROUND_TYPE_NAME_LENGTH, ratingFieldName);
  g_RoundTypeEnabled[g_numRoundTypes] = enabled;
  g_numRoundTypes++;
  return g_numRoundTypes - 1;
}

/*************************
 *                       *
 *  Default round types  *
 *                       *
 *************************/

public void AddStandardRounds() {
  AddRoundType(INVALID_HANDLE, "Rifle", "rifle", RifleHandler, false, true, "rifleRating", true);
  AddRoundType(INVALID_HANDLE, "Pistol", "pistol", PistolHandler, true, true, "pistolRating", true);
  AddRoundType(INVALID_HANDLE, "AWP", "awp", AwpHandler, true, true, "awpRating", true);
  AddRoundType(INVALID_HANDLE, "Scout", "scout", ScoutHandler, true, true, "scoutRating", false);
}

public void RifleHandler(int client) {
  GiveWeapon(client, g_PrimaryWeapon[client]);
  Client_SetHelmet(client, true);
  Client_SetArmor(client, 100);

  int pistolBehavior = g_PistolBehaviorCvar.IntValue;
  if (pistolBehavior == 0 || pistolBehavior == 3) {
    GiveWeapon(client, g_SecondaryWeapon[client]);
  } else if (pistolBehavior == 2) {
    char defaultPistol[WEAPON_NAME_LENGTH];
    g_DefaultPistolCvar.GetString(defaultPistol, sizeof(defaultPistol));
    GiveWeapon(client, defaultPistol);
  }
  Multi1v1_GivePlayerKnife(client);
}

public void PistolHandler(int client) {
  GiveWeapon(client, g_SecondaryWeapon[client]);
  Client_SetHelmet(client, false);
  bool giveKevlar = IsDefaultPistol(g_SecondaryWeapon[client]);
  if (giveKevlar) {
    Client_SetArmor(client, 100);
  } else {
    Client_SetArmor(client, 0);
  }
  Multi1v1_GivePlayerKnife(client);
}

public void AwpHandler(int client) {
  GiveWeapon(client, "weapon_awp");
  Client_SetHelmet(client, true);
  Client_SetArmor(client, 100);

  int pistolBehavior = g_PistolBehaviorCvar.IntValue;
  if (pistolBehavior == 0) {
    GiveWeapon(client, g_SecondaryWeapon[client]);
  } else if (pistolBehavior == 2 || pistolBehavior == 3) {
    char defaultPistol[WEAPON_NAME_LENGTH];
    g_DefaultPistolCvar.GetString(defaultPistol, sizeof(defaultPistol));
    GiveWeapon(client, defaultPistol);
  }
  Multi1v1_GivePlayerKnife(client);
}

public void ScoutHandler(int client) {
  GiveWeapon(client, "weapon_ssg08");
  Client_SetHelmet(client, true);
  Client_SetArmor(client, 100);
  Multi1v1_GivePlayerKnife(client);
}
