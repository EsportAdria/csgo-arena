#define SAME_ARENA_THRESHOLD 1600.0

// Two spawn groups farther apart than this are not an arena. Arena maps stay well below it, the
// team spawns of a normal map are farther apart.
#define MAX_ARENA_LENGTH 3000.0

/**
 * Loads the spawn positions from the map and updates global spawn arrays.
 */
public void Spawns_MapStart() {
  // Note: these are arrays of arrays!
  // Each index corresponds to the data for THAT arena.
  // Example: g_TspawnsList[0] has a handle to another adt array - that array contains
  //   the 3-vectors of spawns.
  g_TSpawnsList = new ArrayList();
  g_TAnglesList = new ArrayList();
  g_CTSpawnsList = new ArrayList();
  g_CTAnglesList = new ArrayList();

  AddTeamSpawns("info_player_terrorist", g_TSpawnsList, g_TAnglesList);
  AddTeamSpawns("info_player_counterterrorist", g_CTSpawnsList, g_CTAnglesList);

  g_maxArenas = PairSpawns();

  Call_StartForward(g_hOnSpawnsFound);
  Call_PushCell(g_CTSpawnsList);
  Call_PushCell(g_CTAnglesList);
  Call_PushCell(g_TSpawnsList);
  Call_PushCell(g_TAnglesList);
  Call_Finish();

  // More Helpful logging for map developers
  bool verbose = g_VerboseSpawnModeCvar.IntValue != 0;
  if (verbose) {
    for (int i = 0; i < g_maxArenas; i++) {
      LogMessage("Arena %d:", i + 1);

      ArrayList ct_spawns = view_as<ArrayList>(g_CTSpawnsList.Get(i));
      for (int j = 0; j < GetArraySize(ct_spawns); j++) {
        float vec[3];
        ct_spawns.GetArray(j, vec);
        LogMessage("  CT Spawn %d: %f %f %f", j + 1, vec[0], vec[1], vec[2]);
      }

      ArrayList t_spawns = view_as<ArrayList>(g_TSpawnsList.Get(i));
      for (int j = 0; j < GetArraySize(t_spawns); j++) {
        float vec[3];
        t_spawns.GetArray(j, vec);
        LogMessage("  T Spawn  %d: %f %f %f", j + 1, vec[0], vec[1], vec[2]);
      }
    }
  }

  if (verbose && g_maxArenas * 2 < GetMaxHumanPlayers()) {
    LogMessage(
        "There may not be enough arenas for the server player count! Found %d arenas (enough for %d players), but max human players=%d",
        g_maxArenas, g_maxArenas * 2, GetMaxHumanPlayers());
  }
}

/**
 * Puts the CT and T spawn groups that are closest to each other at the same index, and drops the
 * groups without a partner. Returns the number of arenas.
 */
static int PairSpawns() {
  int ct = g_CTSpawnsList.Length;
  int t = g_TSpawnsList.Length;
  if (ct == 0 || t == 0) {
    return 0;
  }

  float[] distances = new float[ct * t];
  for (int i = 0; i < ct; i++) {
    for (int j = 0; j < t; j++) {
      distances[i * t + j] = GroupDistance(g_CTSpawnsList.Get(i), g_TSpawnsList.Get(j));
    }
  }

  int[] partner = new int[ct];
  bool[] taken = new bool[t];
  for (int i = 0; i < ct; i++) {
    partner[i] = -1;
  }

  for (int round = 0; round < ct; round++) {
    int bestCt = -1;
    int bestT = -1;
    float best = MAX_ARENA_LENGTH;
    for (int i = 0; i < ct; i++) {
      if (partner[i] != -1)
        continue;
      for (int j = 0; j < t; j++) {
        if (!taken[j] && distances[i * t + j] < best) {
          best = distances[i * t + j];
          bestCt = i;
          bestT = j;
        }
      }
    }
    if (bestCt == -1) {
      break;
    }
    partner[bestCt] = bestT;
    taken[bestT] = true;
  }

  ArrayList tSpawns = new ArrayList();
  ArrayList tAngles = new ArrayList();
  ArrayList ctSpawns = new ArrayList();
  ArrayList ctAngles = new ArrayList();
  for (int i = 0; i < ct; i++) {
    if (partner[i] == -1 || ctSpawns.Length >= MAXPLAYERS)
      continue;
    MoveGroup(g_CTSpawnsList, i, ctSpawns);
    MoveGroup(g_CTAnglesList, i, ctAngles);
    MoveGroup(g_TSpawnsList, partner[i], tSpawns);
    MoveGroup(g_TAnglesList, partner[i], tAngles);
  }

  Spawns_MapEnd();
  g_TSpawnsList = tSpawns;
  g_TAnglesList = tAngles;
  g_CTSpawnsList = ctSpawns;
  g_CTAnglesList = ctAngles;
  return ctSpawns.Length;
}

static void MoveGroup(ArrayList from, int index, ArrayList to) {
  to.Push(from.Get(index));
  from.Set(index, 0);
}

static float GroupDistance(ArrayList first, ArrayList second) {
  float closest = 1.0e30;
  float origin[3];
  for (int i = 0; i < first.Length; i++) {
    first.GetArray(i, origin);
    closest = fmin(closest, DistanceToSpawns(origin, second));
  }
  return closest;
}

static void AddTeamSpawns(const char[] className, ArrayList spawnList, ArrayList angleList) {
  bool verbose = g_VerboseSpawnModeCvar.IntValue != 0;
  float spawn[3];
  float angle[3];

  int ent = -1;
  while ((ent = FindEntityByClassname(ent, className)) != -1) {
    GetEntPropVector(ent, Prop_Data, "m_vecOrigin", spawn);
    GetEntPropVector(ent, Prop_Data, "m_angRotation", angle);
    AddSpawn(spawn, angle, spawnList, angleList);
    if (verbose)
      LogMessage("%s spawn (ent %d) %f %f %f", className, ent, spawn[0], spawn[1], spawn[2]);
  }
}

static void AddSpawn(float spawn[3], float angle[3], ArrayList spawnList, ArrayList angleList) {
  // First scan for a nearby arena to place this spawn into.
  // If one is found - these spawn is pushed onto that arena's list.
  for (int i = 0; i < GetArraySize(spawnList); i++) {
    ArrayList spawns = view_as<ArrayList>(spawnList.Get(i));
    ArrayList angles = view_as<ArrayList>(angleList.Get(i));
    int closestIndex = NearestNeighborIndex(spawn, spawns);

    if (closestIndex >= 0) {
      float closestSpawn[3];
      spawns.GetArray(closestIndex, closestSpawn);
      float dist = GetVectorDistance(spawn, closestSpawn);

      if (dist < SAME_ARENA_THRESHOLD) {
        spawns.PushArray(spawn);
        angles.PushArray(angle);
        return;
      }
    }
  }

  // If no nearby arena was found - create a new list for this newly found arena and push it.
  ArrayList spawns = new ArrayList(3);
  ArrayList angles = new ArrayList(3);
  spawns.PushArray(spawn);
  angles.PushArray(angle);
  PushArrayCell(spawnList, spawns);
  PushArrayCell(angleList, angles);
}

public void Spawns_MapEnd() {
  CloseNestedList(g_TSpawnsList);
  CloseNestedList(g_TAnglesList);
  CloseNestedList(g_CTSpawnsList);
  CloseNestedList(g_CTAnglesList);
}

public float DistanceToSpawns(const float origin[3], ArrayList spawns) {
  float tmp[3];
  float minDist = 1.0e30;
  for (int i = 0; i < spawns.Length; i++) {
    spawns.GetArray(i, tmp, sizeof(tmp));
    minDist = fmin(minDist, GetVectorDistance(origin, tmp));
  }
  return minDist;
}

public float DistanceToArena(const float origin[3], int arena) {
  ArrayList tSpawns = view_as<ArrayList>(g_TSpawnsList.Get(arena - 1));
  ArrayList ctSpawns = view_as<ArrayList>(g_CTSpawnsList.Get(arena - 1));
  return fmin(DistanceToSpawns(origin, tSpawns), DistanceToSpawns(origin, ctSpawns));
}

public int FindClosestArenaNumber(const float origin[3]) {
  float minDist = 0.0;
  int minArena = 0;
  for (int i = 1; i <= g_maxArenas; i++) {
    float dist = DistanceToArena(origin, i);
    if (minArena < 1 || dist < minDist) {
      minArena = i;
      minDist = dist;
    }
  }
  return minArena;
}

public void ShuffleArenas() {
  int numArenas = g_TSpawnsList.Length;
  for (int i = 0; i < numArenas; i++) {
    int j = GetRandomInt(0, numArenas - 1);
    SwapArenas(i, j);
  }
}

public void SwapArenas(int i, int j) {
  g_TAnglesList.SwapAt(i, j);
  g_TSpawnsList.SwapAt(i, j);
  g_CTAnglesList.SwapAt(i, j);
  g_CTSpawnsList.SwapAt(i, j);
}

public Action Command_SpawnInfo(int client, int args) {
  char mapname[PLATFORM_MAX_PATH];
  GetCurrentMap(mapname, sizeof(mapname));
  ReplyToCommand(client, "Spawn info for map %s:", mapname);
  ReplyToCommand(client, " Number of arenas: %d", g_maxArenas);
  for (int i = 0; i < g_maxArenas; i++) {
    ReplyToCommand(client, " Arena %d:", i + 1);

    ArrayList ct_spawns = view_as<ArrayList>(g_CTSpawnsList.Get(i));
    for (int j = 0; j < GetArraySize(ct_spawns); j++) {
      float vec[3];
      ct_spawns.GetArray(j, vec);
      ReplyToCommand(client, "  CT Spawn %d: %f %f %f", j + 1, vec[0], vec[1], vec[2]);
    }

    ArrayList t_spawns = view_as<ArrayList>(g_TSpawnsList.Get(i));
    for (int j = 0; j < GetArraySize(t_spawns); j++) {
      float vec[3];
      t_spawns.GetArray(j, vec);
      ReplyToCommand(client, "  T Spawn  %d: %f %f %f", j + 1, vec[0], vec[1], vec[2]);
    }
  }
  return Plugin_Handled;
}
