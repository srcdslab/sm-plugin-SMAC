/*
    SourceMod Anti-Cheat
    Copyright (C) 2011-2016 SMAC Development Team 
    Copyright (C) 2007-2011 CodingDirect LLC
   
    This program is free software: you can redistribute it and/or modify
    it under the terms of the GNU General Public License as published by
    the Free Software Foundation, either version 3 of the License, or
    (at your option) any later version.

    This program is distributed in the hope that it will be useful,
    but WITHOUT ANY WARRANTY; without even the implied warranty of
    MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
    GNU General Public License for more details.

    You should have received a copy of the GNU General Public License
    along with this program.  If not, see <http://www.gnu.org/licenses/>.
*/
#pragma semicolon 1
#pragma newdecls required

/* SM Includes */
#include <sourcemod>
#include <smac>
#include <smac_cvars>
#undef REQUIRE_PLUGIN
#include <basecomm>

/* Plugin Info */
public Plugin myinfo =
{
    name =          "SMAC ConVar Checker",
    author =        SMAC_AUTHOR,
    description =   "Checks for players using exploitative cvars",
    version =       SMAC_VERSION,
    url =           SMAC_URL
};

/* Globals */
#define CVAR_REPLICATION_DELAY 30

#define TIME_REQUERY_FIRST 20.0
#define TIME_REQUERY_SUBSEQUENT 10.0

#define MAX_REQUERY_ATTEMPTS 4

// smac_cvars_unreadable_action
#define UNREADABLE_LOG  0
#define UNREADABLE_KICK 1

// cvar data
StringMap g_hCvarTrie = null;
ArrayList g_hCvarADT = null;
int g_iADTSize;

// client data
Handle g_hTimer[MAXPLAYERS+1];
int g_iRequeryCount[MAXPLAYERS+1];

int g_iADTIndex[MAXPLAYERS+1] = {-1, ...};
StringMap g_hCurDataTrie[MAXPLAYERS+1];

// settings
ConVar g_hCvarCycleDelay;
ConVar g_hCvarUnreadableAction;

// cvars already logged as unreadable on this map
StringMap g_hUnreadable = null;

// plugin state
bool g_bLateLoad;
bool g_bPluginStarted;

/* Plugin Functions */
public APLRes AskPluginLoad2(Handle myself, bool late, char[] error, int err_max)
{
    g_bLateLoad = late;
    return APLRes_Success;
}

public void OnPluginStart()
{
    LoadTranslations("smac.phrases");
    
    g_hCvarTrie = new StringMap();
    g_hCvarADT = new ArrayList();
    g_hUnreadable = new StringMap();
    
    g_hCvarCycleDelay = SMAC_CreateConVar("smac_cvars_cycle_delay", "30.0", "Seconds to wait between two full passes through the cvar list, per client. (0 = Never pause)", 0, true, 0.0, true, 600.0);
    g_hCvarUnreadableAction = SMAC_CreateConVar("smac_cvars_unreadable_action", "2", "What to do when a client can't report the value of a cvar. (0 = Only log it, 1 = Kick instead of ban, 2 = Same action as a wrong value)", 0, true, 0.0, true, 2.0);

    // Check for plugins first.
    AddCvar(Order_First, "0penscript",                  Comp_NonExist, Action_Ban);
    AddCvar(Order_First, "aim_bot",                     Comp_NonExist, Action_Ban);
    AddCvar(Order_First, "aim_fov",                     Comp_NonExist, Action_Ban);
    AddCvar(Order_First, "bat_version",                 Comp_NonExist, Action_Kick);
    AddCvar(Order_First, "beetlesmod_version",          Comp_NonExist, Action_Kick);
    AddCvar(Order_First, "est_version",                 Comp_NonExist, Action_Kick);
    AddCvar(Order_First, "eventscripts_ver",            Comp_NonExist, Action_Kick);
    AddCvar(Order_First, "fm_attackmode",               Comp_NonExist, Action_Ban);
    AddCvar(Order_First, "lua-engine",                  Comp_NonExist, Action_Ban);
    AddCvar(Order_First, "lua_open",                    Comp_NonExist, Action_Ban);
    AddCvar(Order_First, "mani_admin_plugin_version",   Comp_NonExist, Action_Kick);
    AddCvar(Order_First, "maniadminhacker",             Comp_NonExist, Action_Ban);
    AddCvar(Order_First, "maniadmintakeover",           Comp_NonExist, Action_Ban);
    AddCvar(Order_First, "metamod_version",             Comp_NonExist, Action_Kick);
    AddCvar(Order_First, "openscript",                  Comp_NonExist, Action_Ban);
    AddCvar(Order_First, "openscript_version",          Comp_NonExist, Action_Ban);
    AddCvar(Order_First, "runnscript",                  Comp_NonExist, Action_Ban);
    AddCvar(Order_First, "smadmintakeover",             Comp_NonExist, Action_Ban);
    AddCvar(Order_First, "sourcemod_version",           Comp_NonExist, Action_Kick);
    AddCvar(Order_First, "tb_enabled",                  Comp_NonExist, Action_Ban);
    AddCvar(Order_First, "zb_version",                  Comp_NonExist, Action_Kick);

    // Check for everything else last.
    AddCvar(Order_Last, "cl_clock_correction",          Comp_Equal, Action_Ban, "1.0");
    AddCvar(Order_Last, "cl_leveloverview",             Comp_Equal, Action_Ban, "0.0");
    AddCvar(Order_Last, "cl_overdraw_test",             Comp_Equal, Action_Ban, "0.0");
    AddCvar(Order_Last, "cl_phys_timescale",            Comp_Equal, Action_Ban, "1.0");
    AddCvar(Order_Last, "cl_showevents",                Comp_Equal, Action_Ban, "0.0");

    // Insurgency does not mark this as a cheat.
    if (SMAC_GetGameType() == Game_INS)
    {
        AddCvar(Order_Last, "fog_enable",               Comp_Equal, Action_Kick, "1.0");
    }

    AddCvar(Order_Last, "host_timescale",               Comp_Replicated, Action_Ban);
    AddCvar(Order_Last, "mat_dxlevel",                  Comp_Greater, Action_Kick, "80.0");
    AddCvar(Order_Last, "mat_fillrate",                 Comp_Equal, Action_Ban, "0.0");
    AddCvar(Order_Last, "mat_measurefillrate",          Comp_Equal, Action_Ban, "0.0");
    AddCvar(Order_Last, "mat_proxy",                    Comp_Equal, Action_Ban, "0.0");
    AddCvar(Order_Last, "mat_showlowresimage",          Comp_Equal, Action_Ban, "0.0");
    AddCvar(Order_Last, "mat_wireframe",                Comp_Equal, Action_Ban, "0.0");
    AddCvar(Order_Last, "mem_force_flush",              Comp_Equal, Action_Ban, "0.0");
    AddCvar(Order_Last, "mp_fadetoblack",               Comp_Replicated, Action_Ban);
    AddCvar(Order_Last, "r_aspectratio",                Comp_Equal, Action_Ban, "0.0");
    AddCvar(Order_Last, "r_colorstaticprops",           Comp_Equal, Action_Ban, "0.0");
    AddCvar(Order_Last, "r_dispwalkable",               Comp_Equal, Action_Ban, "0.0");
    AddCvar(Order_Last, "r_drawbeams",                  Comp_Equal, Action_Ban, "1.0");
    AddCvar(Order_Last, "r_drawbrushmodels",            Comp_Equal, Action_Ban, "1.0");
    AddCvar(Order_Last, "r_drawclipbrushes",            Comp_Equal, Action_Ban, "0.0");
    AddCvar(Order_Last, "r_drawdecals",                 Comp_Equal, Action_Ban, "1.0");
    AddCvar(Order_Last, "r_drawentities",               Comp_Equal, Action_Ban, "1.0");
    AddCvar(Order_Last, "r_drawmodelstatsoverlay",      Comp_Equal, Action_Ban, "0.0");
    AddCvar(Order_Last, "r_drawopaqueworld",            Comp_Equal, Action_Ban, "1.0");
    AddCvar(Order_Last, "r_drawothermodels",            Comp_Equal, Action_Ban, "1.0");
    AddCvar(Order_Last, "r_drawparticles",              Comp_Equal, Action_Ban, "1.0");
    AddCvar(Order_Last, "r_drawrenderboxes",            Comp_Equal, Action_Ban, "0.0");
    AddCvar(Order_Last, "r_drawskybox",                 Comp_Equal, Action_Ban, "1.0");
    AddCvar(Order_Last, "r_drawtranslucentworld",       Comp_Equal, Action_Ban, "1.0");
    AddCvar(Order_Last, "r_shadowwireframe",            Comp_Equal, Action_Ban, "0.0");
    AddCvar(Order_Last, "r_skybox",                     Comp_Equal, Action_Ban, "1.0");
    AddCvar(Order_Last, "r_visocclusion",               Comp_Equal, Action_Ban, "0.0");
    AddCvar(Order_Last, "snd_show",                     Comp_Equal, Action_Ban, "0.0");
    AddCvar(Order_Last, "snd_visualize",                Comp_Equal, Action_Ban, "0.0");
    AddCvar(Order_Last, "sv_allowminmodels",            Comp_Replicated, Action_Ban);
    AddCvar(Order_Last, "sv_cheats",                    Comp_Replicated, Action_Ban);
    AddCvar(Order_Last, "sv_competitive_minspec",       Comp_Replicated, Action_Ban);
    AddCvar(Order_Last, "sv_consistency",               Comp_Replicated, Action_Ban);
    AddCvar(Order_Last, "sv_footsteps",                 Comp_Replicated, Action_Ban);
    AddCvar(Order_Last, "vcollide_wireframe",           Comp_Equal, Action_Ban, "0.0");
    
    // Commands.
    RegAdminCmd("smac_addcvar", Command_AddCvar, ADMFLAG_ROOT, "Add cvar to checking.");
    RegAdminCmd("smac_removecvar", Command_RemCvar, ADMFLAG_ROOT, "Remove cvar from checking.");
    
    // scramble ordering.
    if (g_iADTSize)
    {
        ScrambleCvars();
    }
    
    // Start on all clients.
    if (g_bLateLoad)
    {
        for (int i = 1; i <= MaxClients; i++)
        {
            if (IsClientInGame(i) && IsClientAuthorized(i))
            {
                OnClientPostAdminCheck(i);
            }
        }
    }
    
    g_bPluginStarted = true;
}

public void OnClientPostAdminCheck(int client)
{
    if (!IsFakeClient(client))
    {
        SetTimer(g_hTimer[client], CreateTimer(0.1, Timer_QueryNextCvar, client, TIMER_REPEAT));
    }
}

public void OnClientDisconnect(int client)
{
    if (!IsFakeClient(client))
    {
        g_hCurDataTrie[client] = null;
        g_iADTIndex[client] = -1;
        g_iRequeryCount[client] = 0;
        SetTimer(g_hTimer[client], null);
    }
}

public Action Command_AddCvar(int client,int args)
{
    if (args >= 3 && args <= 5)
    {
        char sCvar[MAX_CVAR_NAME_LEN];
        GetCmdArg(1, sCvar, sizeof(sCvar));

        if (!IsValidConVarName(sCvar))
        {
            ReplyToCommand(client, "\"%s\" is not a valid convar.", sCvar);
            return Plugin_Handled;
        }

        char sCompType[16], sAction[16];

        GetCmdArg(2, sCompType, sizeof(sCompType));
        GetCmdArg(3, sAction, sizeof(sAction));

        char sValue[MAX_CVAR_VALUE_LEN], sValue2[MAX_CVAR_VALUE_LEN];

        if (args >= 4)
        {
            GetCmdArg(4, sValue, sizeof(sValue));
        }
        
        if (args >= 5)
        {
            GetCmdArg(5, sValue2, sizeof(sValue2));
        }

        if (AddCvar(Order_Last, sCvar, GetCompTypeInt(sCompType), GetCActionInt(sAction), sValue, sValue2))
        {
            ReplyToCommand(client, "%s successfully added.", sCvar);
            return Plugin_Handled;
        }
    }

    ReplyToCommand(client, "Usage: smac_addcvar <cvar> <comptype> <action> <value> <value2>");
    return Plugin_Handled;
}

bool AddCvar(CvarOrder COrder, char[] sCvar, CvarComp CCompType, CvarAction CAction, const char[] sValue = "", const char[] sValue2 = "")
{
    if (CCompType == Comp_Invalid || CAction == Action_Invalid)
    {
        return false;
    }
    
    // Trie is case sensitive.
    StringToLower(sCvar);

    char sNewValue[MAX_CVAR_VALUE_LEN];
    ConVar hCvar;

    if (CCompType == Comp_Replicated)
    {
        hCvar = FindConVar(sCvar);

        if (hCvar == null || !(hCvar.Flags & FCVAR_REPLICATED))
        {
            return false;
        }
        
        hCvar.GetString(sNewValue, sizeof(sNewValue));
    }
    else
    {
        strcopy(sNewValue, sizeof(sNewValue), sValue);
    }

    StringMap hDataTrie;

    if (g_hCvarTrie.GetValue(sCvar, hDataTrie))
    {
        //SetTrieValue(hDataTrie, Cvar_Order, COrder);
        hDataTrie.SetString(Cvar_Name, sCvar);
        hDataTrie.SetValue(Cvar_CompType, CCompType);
        hDataTrie.SetValue(Cvar_Action, CAction);
        hDataTrie.SetString(Cvar_Value, sNewValue);
        hDataTrie.SetString(Cvar_Value2, sValue2);
        //SetTrieValue(hDataTrie, Cvar_ReplicatedTime, 0);
    }
    else
    {
        // Setup cvar data
        hDataTrie = new StringMap();

        hDataTrie.SetValue(Cvar_Order, COrder);
        hDataTrie.SetString(Cvar_Name, sCvar);
        hDataTrie.SetValue(Cvar_CompType, CCompType);
        hDataTrie.SetValue(Cvar_Action, CAction);
        hDataTrie.SetString(Cvar_Value, sNewValue);
        hDataTrie.SetString(Cvar_Value2, sValue2);
        hDataTrie.SetValue(Cvar_ReplicatedTime, 0);

        // Add cvar to lists
        g_hCvarTrie.SetValue(sCvar, hDataTrie);
        g_hCvarADT.Push(hDataTrie);
        g_iADTSize = g_hCvarADT.Length;

        // Begin replication
        if (CCompType == Comp_Replicated)
        {
            hCvar.AddChangeHook(OnConVarChanged);
            ReplicateToAll(hCvar, sNewValue);
        }

        // Scramble
        if (g_bPluginStarted)
        {
            ScrambleCvars();
        }
    }

    return true;
}

public Action Command_RemCvar(int client,int args)
{
    if (args == 1)
    {
        char sCvar[MAX_CVAR_NAME_LEN];
        GetCmdArg(1, sCvar, sizeof(sCvar));

        if (RemCvar(sCvar))
        {
            ReplyToCommand(client, "%s successfully removed.", sCvar);
        }
        else
        {
            ReplyToCommand(client, "%s was not found.", sCvar);
        }
        
        return Plugin_Handled;
    }

    ReplyToCommand(client, "Usage: smac_removecvar <cvar>");
    return Plugin_Handled;
}

bool RemCvar(char[] sCvar)
{
    StringMap hDataTrie;
    
    // Trie is case sensitive.
    StringToLower(sCvar);
    
    // Are you listed?
    if (!g_hCvarTrie.GetValue(sCvar, hDataTrie))
    {
        return false;
    }

    // Invalidate active queries.
    for (int i = 1; i <= MaxClients; i++)
    {
        if (g_hCurDataTrie[i] == hDataTrie)
        {
            g_hCurDataTrie[i] = null;
        }
    }

    // Disable replication
    CvarComp SCCompType;
    hDataTrie.GetValue(Cvar_CompType, SCCompType);

    if (SCCompType == Comp_Replicated)
    {
        FindConVar(sCvar).RemoveChangeHook(OnConVarChanged);
    }

    // Remove relevant entries
    g_hCvarTrie.Remove(sCvar);
    g_hCvarADT.Erase(g_hCvarADT.FindValue(hDataTrie));
    g_iADTSize = g_hCvarADT.Length;
    delete hDataTrie;

    return true;
}

public Action Timer_QueryNextCvar(Handle timer, any client)
{
    // No cvars in the list
    if (!g_iADTSize)
    {
        return Plugin_Continue;
    }

    // Get next cvar
    if (++g_iADTIndex[client] >= g_iADTSize)
    {
        // The whole list has been checked, pause before the next pass.
        float fDelay = g_hCvarCycleDelay.FloatValue;

        if (fDelay > 0.0)
        {
            g_iADTIndex[client] = -1;
            g_hTimer[client] = CreateTimer(fDelay, Timer_StartNextPass, client);
            return Plugin_Stop;
        }

        g_iADTIndex[client] = 0;
    }

    StringMap hDataTrie = g_hCvarADT.Get(g_iADTIndex[client]);

    if (IsReplicating(hDataTrie))
    {
        return Plugin_Continue;
    }

    // Attempt to query it
    char sCvar[MAX_CVAR_NAME_LEN];
    hDataTrie.GetString(Cvar_Name, sCvar, sizeof(sCvar));

    if (QueryClientConVar(client, sCvar, OnConVarQueryFinished, GetClientSerial(client)) == QUERYCOOKIE_FAILED)
    {
        return Plugin_Continue;
    }

    // Success!
    g_hCurDataTrie[client] = hDataTrie;
    g_hTimer[client] = CreateTimer(TIME_REQUERY_FIRST, Timer_RequeryCvar, client);
    return Plugin_Stop;
}

public Action Timer_StartNextPass(Handle timer, any client)
{
    g_hTimer[client] = CreateTimer(0.1, Timer_QueryNextCvar, client, TIMER_REPEAT);
    return Plugin_Stop;
}

public Action Timer_RequeryCvar(Handle timer, any client)
{
    // Have we had enough?
    if (++g_iRequeryCount[client] > MAX_REQUERY_ATTEMPTS)
    {
        g_hTimer[client] = null;
        KickClient(client, "%t", "SMAC_FailedToReply");
        return Plugin_Stop;
    }

    // Did the query get invalidated?
    if (g_hCurDataTrie[client] != null && !IsReplicating(g_hCurDataTrie[client]))
    {
        char sCvar[MAX_CVAR_NAME_LEN];
        g_hCurDataTrie[client].GetString(Cvar_Name, sCvar, sizeof(sCvar));

        if (QueryClientConVar(client, sCvar, OnConVarQueryFinished, GetClientSerial(client)) != QUERYCOOKIE_FAILED)
        {
            g_hTimer[client] = CreateTimer(TIME_REQUERY_SUBSEQUENT, Timer_RequeryCvar, client);
            return Plugin_Stop;
        }
    }
    
    g_hTimer[client] = CreateTimer(0.1, Timer_QueryNextCvar, client, TIMER_REPEAT);
    return Plugin_Stop;
}

public void OnMapStart()
{
    g_hUnreadable.Clear();
}

public void OnConVarQueryFinished(QueryCookie cookie,int client, ConVarQueryResult result, const char[] cvarName, const char[] cvarValue, any serial)
{
    if (GetClientFromSerial(serial) != client)
    {
        return;
    }
    
    // Did we expect this query?
    StringMap hDataTrie = g_hCurDataTrie[client];

    if (hDataTrie == null)
    {
        return;
    }

    // Stored names are lowercase (the trie key), so a case-insensitive
    // compare matches what a lowercased trie lookup would.
    char sCvar[MAX_CVAR_NAME_LEN];
    hDataTrie.GetString(Cvar_Name, sCvar, sizeof(sCvar));

    if (!StrEqual(cvarName, sCvar, false))
    {
        return;
    }

    // Prepare the next query.
    g_hCurDataTrie[client] = null;
    g_iRequeryCount[client] = 0;
    SetTimer(g_hTimer[client], CreateTimer(0.1, Timer_QueryNextCvar, client, TIMER_REPEAT));

    // Initialize data
    CvarComp SCCompType; 
    char sValue[MAX_CVAR_VALUE_LEN], sValue2[MAX_CVAR_VALUE_LEN], sKickMessage[255];
    bool bUnreadable;
    hDataTrie.GetValue(Cvar_CompType, SCCompType);
    hDataTrie.GetString(Cvar_Value, sValue, sizeof(sValue));
    hDataTrie.GetString(Cvar_Value2, sValue2, sizeof(sValue2));

    // Check query results
    if (result == ConVarQuery_Okay)
    {
        if (IsReplicating(hDataTrie))
        {
            return;
        }

        switch (SCCompType)
        {
            case Comp_Equal:
            {
                if (StringToFloat(cvarValue) == StringToFloat(sValue))
                {
                    return;
                }

                FormatEx(sKickMessage, sizeof(sKickMessage), "%T", "SMAC_ShouldEqual", client, sCvar, sValue, cvarValue);
            }
            case Comp_StrEqual:
            {
                if (StrEqual(cvarValue, sValue))
                {
                    return;
                }

                FormatEx(sKickMessage, sizeof(sKickMessage), "%T", "SMAC_ShouldEqual", client, sCvar, sValue, cvarValue);
            }
            case Comp_Replicated:
            {
                // The same number can be written differently on each side ("1" and "1.0").
                if (StrEqual(cvarValue, sValue) || IsSameNumber(cvarValue, sValue))
                {
                    return;
                }

                FormatEx(sKickMessage, sizeof(sKickMessage), "%T", "SMAC_ShouldEqual", client, sCvar, sValue, cvarValue);
            }
            case Comp_Greater:
            {
                if (StringToFloat(cvarValue) >= StringToFloat(sValue))
                {
                    return;
                }

                FormatEx(sKickMessage, sizeof(sKickMessage), "%T", "SMAC_ShouldBeGreater", client, sCvar, sValue, cvarValue);
            }
            case Comp_Less:
            {
                if (StringToFloat(cvarValue) <= StringToFloat(sValue))
                {
                    return;
                }

                FormatEx(sKickMessage, sizeof(sKickMessage), "%T", "SMAC_ShouldBeLess", client, sCvar, sValue, cvarValue);
            }
            case Comp_Between:
            {
                if (StringToFloat(cvarValue) >= StringToFloat(sValue) && StringToFloat(cvarValue) <= StringToFloat(sValue2))
                {
                    return;
                }
                
                FormatEx(sKickMessage, sizeof(sKickMessage), "%T", "SMAC_ShouldBeBetween", client, sCvar, sValue, sValue2, cvarValue);
            }
            case Comp_Outside:
            {
                if (StringToFloat(cvarValue) < StringToFloat(sValue) || StringToFloat(cvarValue) > StringToFloat(sValue2))
                {
                    return;
                }
                
                FormatEx(sKickMessage, sizeof(sKickMessage), "%T", "SMAC_ShouldBeOutside", client, sCvar, sValue, sValue2, cvarValue);
            }
            default:
            {
                FormatEx(sKickMessage, sizeof(sKickMessage), "ConVar %s violation", sCvar);
            }
        }
    }
    else if (SCCompType == Comp_NonExist)
    {
        if (result == ConVarQuery_NotFound)
        {
            return;
        }

        FormatEx(sKickMessage, sizeof(sKickMessage), "ConVar %s violation", sCvar);
    }
    else
    {
        // The client has no value to compare: not found, not valid or protected.
        if (g_hCvarUnreadableAction.IntValue == UNREADABLE_LOG)
        {
            LogUnreadable(client, sCvar, result);
            return;
        }

        bUnreadable = true;
        FormatEx(sKickMessage, sizeof(sKickMessage), "ConVar %s violation", sCvar);
    }

    // The client failed relevant checks.
    CvarAction CAction;
    hDataTrie.GetValue(Cvar_Action, CAction);

    if (bUnreadable && CAction == Action_Ban && g_hCvarUnreadableAction.IntValue == UNREADABLE_KICK)
    {
        CAction = Action_Kick;
    }

    KeyValues info = new KeyValues("");

    info.SetString("cvar", sCvar);
    info.SetNum("comptype", view_as<int>(SCCompType));
    info.SetNum("actiontype", view_as<int>(CAction));
    info.SetString("cvarvalue", cvarValue);
    info.SetString("value", sValue);
    info.SetString("value2", sValue2);
    info.SetNum("result", view_as<int>(result));

    if (SMAC_CheatDetected(client, Detection_CvarViolation, info) == Plugin_Continue)
    {
        SMAC_PrintAdminNotice("%t", "SMAC_CvarViolation", client, sCvar);

        char sResult[16], sCompType[16];
        GetQueryResultString(result, sResult, sizeof(sResult));
        GetCompTypeString(SCCompType, sCompType, sizeof(sCompType));

        switch (CAction)
        {
            case Action_Mute:
            {
                if (!BaseComm_IsClientMuted(client))
                {
                    PrintToChatAll("%t%t", "SMAC_Tag", "SMAC_Muted", client);
                    BaseComm_SetClientMute(client, true);
                }
            }
            case Action_Kick:
            {
                SMAC_LogAction(client, "was kicked for failing checks on convar \"%s\". result \"%s\" | CompType: \"%s\" | cvarValue \"%s\" | value: \"%s\" | value2: \"%s\"", 
                                    sCvar, sResult, sCompType, cvarValue, sValue, sValue2);
                KickClient(client, "\n%s", sKickMessage);
            }
            case Action_Ban:
            {
                SMAC_LogAction(client, "was banned for failing checks on convar \"%s\". result \"%s\" | CompType: \"%s\" | cvarValue \"%s\" | value: \"%s\" | value2: \"%s\"", 
                                    sCvar, sResult, sCompType, cvarValue, sValue, sValue2);
                SMAC_Ban(client, "ConVar %s violation", sCvar);
            }
        }
    }

    delete info;
}

void LogUnreadable(int client, const char[] sCvar, ConVarQueryResult result)
{
    // Once per cvar and per map, every client may be in this case.
    if (!g_hUnreadable.SetValue(sCvar, true, false))
    {
        return;
    }

    char sResult[16];
    GetQueryResultString(result, sResult, sizeof(sResult));
    SMAC_Log("Convar \"%s\" could not be checked on %L: result \"%s\". No action taken, not logged again on this map.", sCvar, client, sResult);
}

public void OnConVarChanged(ConVar convar, char[] oldValue, char[] newValue)
{
    char sCvar[MAX_CVAR_NAME_LEN];
    StringMap hDataTrie;

    convar.GetName(sCvar, sizeof(sCvar));
    StringToLower(sCvar);

    if (!g_hCvarTrie.GetValue(sCvar, hDataTrie))
    {
        return;
    }

    hDataTrie.SetString(Cvar_Value, newValue);
    hDataTrie.SetValue(Cvar_ReplicatedTime, GetTime() + CVAR_REPLICATION_DELAY);

    // sv_cheats, if enabled, will false positive on client-side cheat commands.
    if (StrEqual(sCvar, "sv_cheats") && StringToInt(newValue) != 0)
    {
        convar.SetInt(0, true, true);
        return;
    }

    ReplicateToAll(convar, newValue);
}

void ScrambleCvars()
{
    Handle[][] hCvarADTs = new Handle[view_as<int>(Order_MAX)][g_iADTSize];
    StringMap hDataTrie;
    int iOrder, iADTIndex[view_as<int>(Order_MAX)];

    for (int i = 0; i < g_iADTSize; i++)
    {
        hDataTrie = g_hCvarADT.Get(i);
        hDataTrie.GetValue(Cvar_Order, iOrder);

        hCvarADTs[iOrder][iADTIndex[iOrder]++] = hDataTrie;
    }

    g_hCvarADT.Clear();

    for (int i = 0; i < view_as<int>(Order_MAX); i++)
    {
        if (iADTIndex[i] > 0)
        {
            SortIntegers(view_as<int>(hCvarADTs[i]), iADTIndex[i], Sort_Random);

            for (int j = 0; j < iADTIndex[i]; j++)
            {
                g_hCvarADT.Push(hCvarADTs[i][j]);
            }
        }
    }
}

bool IsSameNumber(const char[] sValue1, const char[] sValue2)
{
    float fValue1, fValue2;
    int iLength1 = StringToFloatEx(sValue1, fValue1);
    int iLength2 = StringToFloatEx(sValue2, fValue2);

    // Both strings must be numbers from start to end.
    if (!iLength1 || !iLength2 || sValue1[iLength1] != '\0' || sValue2[iLength2] != '\0')
    {
        return false;
    }

    return fValue1 == fValue2;
}

bool IsReplicating(StringMap hDataTrie)
{
    int iReplicatedTime;
    hDataTrie.GetValue(Cvar_ReplicatedTime, iReplicatedTime);

    return (iReplicatedTime > GetTime());
}