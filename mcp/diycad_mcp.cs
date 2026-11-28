// DIY.CAD MCP server (stdio).
//
// AI applications start this small program and talk to it over stdin / stdout (Model Context Protocol, one JSON-RPC
// message per line). It answers the protocol itself and forwards tool calls to the running DIY.CAD window over
// 127.0.0.1 (see src/ai/ai_bridge.gd). It opens no port, reads no CAD files and runs nothing except DIY.CAD.exe in
// its own folder.
//
// Supported protocol versions: 2026-07-28 (stateless, server/discover) and 2024-11-05 ... 2025-11-25 (initialize).
// Built with the C# compiler that is part of Windows (.NET Framework 4, C# 5): see build_mcp.bat.

using System;
using System.Collections;
using System.Collections.Concurrent;
using System.Collections.Generic;
using System.Diagnostics;
using System.IO;
using System.Net;
using System.Net.Sockets;
using System.Reflection;
using System.Text;
using System.Threading;
using System.Web.Script.Serialization;

[assembly: AssemblyTitle("DIY.CAD MCP server")]
[assembly: AssemblyDescription("Lets AI applications use DIY.CAD (Model Context Protocol)")]
[assembly: AssemblyCompany("DIY.CAD")]
[assembly: AssemblyProduct("DIY.CAD")]

/// <summary>An error whose message is meant for the AI (returned as a tool result, not as a protocol error).</summary>
class ToolException : Exception
{
    public ToolException(string message) : base(message) { }
}

static class Json
{
    static JavaScriptSerializer Make()
    {
        return new JavaScriptSerializer { MaxJsonLength = int.MaxValue, RecursionLimit = 100 };
    }

    public static object Parse(string s) { return Make().DeserializeObject(s); }
    public static string Write(object o) { return Make().Serialize(o); }

    public static Dictionary<string, object> Obj(params object[] pairs)
    {
        var d = new Dictionary<string, object>();
        for (int i = 0; i + 1 < pairs.Length; i += 2) d[(string)pairs[i]] = pairs[i + 1];
        return d;
    }

    public static Dictionary<string, object> Get(Dictionary<string, object> d, string key)
    {
        object v;
        return d != null && d.TryGetValue(key, out v) ? v as Dictionary<string, object> : null;
    }

    public static string Str(Dictionary<string, object> d, string key)
    {
        object v;
        return d != null && d.TryGetValue(key, out v) ? v as string : null;
    }
}

static class Server
{
    const string Modern = "2026-07-28";
    static readonly string[] Legacy = { "2025-11-25", "2025-06-18", "2025-03-26", "2024-11-05" };
    const string MetaVersion = "io.modelcontextprotocol/protocolVersion";
    const string MetaCaps = "io.modelcontextprotocol/clientCapabilities";
    const string MetaClient = "io.modelcontextprotocol/clientInfo";
    const string MetaServer = "io.modelcontextprotocol/serverInfo";

    class Job
    {
        public object Id;
        public string Key, Tool, Client;
        public object Args;
        public bool IsModern;
        public volatile bool Cancelled;
    }

    static TextWriter output;
    static readonly object outLock = new object();
    static readonly BlockingCollection<Job> jobs = new BlockingCollection<Job>();
    static readonly ConcurrentDictionary<string, Job> active = new ConcurrentDictionary<string, Job>();
    static readonly HashSet<string> toolNames = new HashSet<string>();
    static object tools;
    static string instructions = "";
    static string legacyClient = "";

    static int Main(string[] args)
    {
        var utf8 = new UTF8Encoding(false);
        LoadTools(utf8);
        if (args.Length > 0 && args[0] == "--version")
        {
            Console.WriteLine("DIY.CAD MCP server " + Version());
            return 0;
        }
        var input = new StreamReader(Console.OpenStandardInput(), utf8);
        output = new StreamWriter(Console.OpenStandardOutput(), utf8) { NewLine = "\n", AutoFlush = true };
        new Thread(Work) { IsBackground = true }.Start();
        try
        {
            string line;
            while ((line = input.ReadLine()) != null)
            {
                line = line.Trim().TrimStart('﻿');
                if (line.Length > 0) Handle(line);
            }
        }
        catch (IOException) { }
        return 0;   // stdin closed: the application has quit (the worker is a background thread)
    }

    static string Version()
    {
        var v = Assembly.GetExecutingAssembly().GetName().Version;
        return v.Major + "." + v.Minor + "." + v.Build;
    }

    static void LoadTools(Encoding utf8)
    {
        using (var s = Assembly.GetExecutingAssembly().GetManifestResourceStream("tools.json"))
        using (var r = new StreamReader(s, utf8))
        {
            var d = (Dictionary<string, object>)Json.Parse(r.ReadToEnd());
            instructions = (string)d["instructions"];
            tools = d["tools"];
            foreach (Dictionary<string, object> t in (IEnumerable)tools) toolNames.Add((string)t["name"]);
        }
    }

    // ------------------------------------------------------------------ output

    static void Send(Dictionary<string, object> message)
    {
        string text = Json.Write(message);
        lock (outLock)
        {
            try { output.WriteLine(text); }
            catch (IOException) { Environment.Exit(0); }
        }
    }

    static void Error(object id, int code, string message, object data)
    {
        var err = Json.Obj("code", code, "message", message);
        if (data != null) err["data"] = data;
        Send(Json.Obj("jsonrpc", "2.0", "id", id, "error", err));
    }

    static Dictionary<string, object> ServerInfo()
    {
        return Json.Obj("name", "diycad", "version", Version());
    }

    static void Result(object id, Dictionary<string, object> result, bool modern)
    {
        if (modern)
        {
            result["resultType"] = "complete";
            result["_meta"] = Json.Obj(MetaServer, ServerInfo());
        }
        Send(Json.Obj("jsonrpc", "2.0", "id", id, "result", result));
    }

    static Dictionary<string, object> ToolError(string message)
    {
        return Json.Obj("content", new object[] { Json.Obj("type", "text", "text", message) }, "isError", true);
    }

    // ------------------------------------------------------------------ protocol

    static void Handle(string line)
    {
        object parsed;
        try { parsed = Json.Parse(line); }
        catch (Exception)
        {
            Error(null, -32700, "Parse error", null);
            return;
        }
        var msg = parsed as Dictionary<string, object>;
        if (msg == null)
        {
            Error(null, -32600, "Invalid request: one JSON-RPC object per line is expected", null);
            return;
        }
        object id;
        bool hasId = msg.TryGetValue("id", out id);
        string method = Json.Str(msg, "method");
        if (method == null)
        {
            // A response (this server sends no requests) is ignored
            if (hasId && !msg.ContainsKey("result") && !msg.ContainsKey("error")) Error(id, -32600, "Invalid request", null);
            return;
        }
        var prm = Json.Get(msg, "params");
        if (!hasId)
        {
            if (method == "notifications/cancelled") Cancel(prm);
            return;
        }
        if (!(id is string || id is int || id is long || id is decimal || id is double))
        {
            Error(null, -32600, "Invalid request: id must be a string or a number", null);
            return;
        }
        try { Request(id, method, prm); }
        catch (Exception e)
        {
            Console.Error.WriteLine(e);
            Error(id, -32603, "Internal error", null);
        }
    }

    static void Cancel(Dictionary<string, object> prm)
    {
        object rid;
        Job job;
        if (prm != null && prm.TryGetValue("requestId", out rid) && rid != null && active.TryGetValue(Json.Write(rid), out job))
            job.Cancelled = true;
    }

    static void Request(object id, string method, Dictionary<string, object> prm)
    {
        // Requests of the 2026-07-28 version carry the protocol version in _meta; older clients use initialize
        var meta = Json.Get(prm, "_meta");
        bool modern = meta != null && meta.ContainsKey(MetaVersion);
        if (modern)
        {
            string asked = Json.Str(meta, MetaVersion);
            if (asked == null)
            {
                Error(id, -32602, "Invalid params: " + MetaVersion + " must be a string", null);
                return;
            }
            if (asked != Modern)
            {
                var all = new List<string> { Modern };
                all.AddRange(Legacy);
                Error(id, -32022, "Unsupported protocol version", Json.Obj("supported", all, "requested", asked));
                return;
            }
            if (Json.Get(meta, MetaCaps) == null)
            {
                Error(id, -32602, "Invalid params: " + MetaCaps + " is required", null);
                return;
            }
        }
        switch (method)
        {
            case "initialize":
                if (modern) break;
                string want = Json.Str(prm, "protocolVersion");
                legacyClient = ClientName(Json.Get(prm, "clientInfo"));
                Result(id, Json.Obj(
                    "protocolVersion", Array.IndexOf(Legacy, want) >= 0 ? want : Legacy[0],
                    "capabilities", Json.Obj("tools", Json.Obj()),
                    "serverInfo", ServerInfo(),
                    "instructions", instructions), false);
                return;
            case "ping":
                if (modern) break;
                Result(id, Json.Obj(), false);
                return;
            case "server/discover":
                if (!modern)
                {
                    Error(id, -32602, "Invalid params: " + MetaVersion + " is required", null);
                    return;
                }
                Result(id, Json.Obj(
                    "supportedVersions", new[] { Modern },
                    "capabilities", Json.Obj("tools", Json.Obj()),
                    "instructions", instructions,
                    "ttlMs", 3600000,
                    "cacheScope", "public"), true);
                return;
            case "tools/list":
                var list = Json.Obj("tools", tools);
                if (modern)
                {
                    list["ttlMs"] = 3600000;
                    list["cacheScope"] = "public";
                }
                Result(id, list, modern);
                return;
            case "tools/call":
                CallTool(id, prm, modern, modern ? ClientName(Json.Get(meta, MetaClient)) : legacyClient);
                return;
        }
        Error(id, -32601, "Method not found: " + method, null);
    }

    static string ClientName(Dictionary<string, object> info)
    {
        return Json.Str(info, "title") ?? Json.Str(info, "name") ?? "";
    }

    static void CallTool(object id, Dictionary<string, object> prm, bool modern, string client)
    {
        string name = Json.Str(prm, "name");
        if (name == null || !toolNames.Contains(name))
        {
            Error(id, -32602, "Unknown tool: " + name, null);
            return;
        }
        object args;
        if (!prm.TryGetValue("arguments", out args) || args == null) args = Json.Obj();
        if (!(args is Dictionary<string, object>))
        {
            Error(id, -32602, "Invalid params: arguments must be an object", null);
            return;
        }
        var job = new Job { Id = id, Key = Json.Write(id), Tool = name, Args = args, Client = client, IsModern = modern };
        if (!active.TryAdd(job.Key, job))
        {
            Error(id, -32600, "Invalid request: this id is already in use", null);
            return;
        }
        jobs.Add(job);
    }

    /// <summary>Runs tool calls one at a time, so that the protocol stays responsive meanwhile.</summary>
    static void Work()
    {
        var link = new AppLink();
        foreach (var job in jobs.GetConsumingEnumerable())
        {
            Dictionary<string, object> result = null;
            if (!job.Cancelled)
            {
                try { result = link.Call(job.Tool, job.Args, job.Client, () => job.Cancelled); }
                catch (ToolException e) { result = ToolError(e.Message); }
                catch (Exception e)
                {
                    Console.Error.WriteLine(e);
                    link.Close();
                    result = ToolError("Unexpected error in the DIY.CAD MCP server: " + e.GetType().Name);
                }
            }
            Job removed;
            active.TryRemove(job.Key, out removed);
            if (!job.Cancelled && result != null) Result(job.Id, result, job.IsModern);
        }
    }
}

/// <summary>The connection to the DIY.CAD window.</summary>
class AppLink
{
    const string Proto = "diycad-ai-1";
    const int StartWaitMs = 40000;
    const int ReplyMs = 120000;

    TcpClient tcp;
    StreamReader reader;
    NetworkStream stream;
    int next = 1;

    static string Dir()
    {
        // DIYCAD_AI_DIR is only used by the tests
        string dir = Environment.GetEnvironmentVariable("DIYCAD_AI_DIR");
        if (!string.IsNullOrEmpty(dir)) return dir;
        return Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.ApplicationData),
            "Godot", "app_userdata", "DIY.CAD", "ai");
    }

    public void Close()
    {
        if (tcp != null) tcp.Close();
        tcp = null;
        reader = null;
        stream = null;
    }

    bool Alive()
    {
        if (tcp == null) return false;
        try
        {
            var s = tcp.Client;
            // Readable without data means that the other side has closed the connection
            return !(s.Poll(0, SelectMode.SelectRead) && s.Available == 0);
        }
        catch (SocketException) { return false; }
        catch (ObjectDisposedException) { return false; }
    }

    public Dictionary<string, object> Call(string tool, object args, string client, Func<bool> cancelled)
    {
        if (!Alive())
        {
            Close();
            if (!Connect(client)) StartApp(client, cancelled);
        }
        if (cancelled()) return null;
        int id = next++;
        try
        {
            Write(Json.Obj("id", id, "tool", tool, "args", args));
            string line = reader.ReadLine();
            if (line == null) throw new IOException("closed");
            var reply = Json.Parse(line) as Dictionary<string, object>;
            object rid, content, isError;
            if (reply == null || !reply.TryGetValue("id", out rid) || Convert.ToDouble(rid) != id || !reply.TryGetValue("content", out content))
                throw new IOException("unexpected reply");
            reply.TryGetValue("isError", out isError);
            return Json.Obj("content", content, "isError", isError is bool && (bool)isError);
        }
        catch (Exception e)
        {
            Close();
            if (!(e is IOException || e is SocketException || e is ObjectDisposedException || e is ArgumentException || e is InvalidOperationException))
                throw;
            // Not sent again: the command may already have been carried out
            throw new ToolException("The connection to DIY.CAD was lost during this command, so it may or may not have been carried out. Call get_state to check before trying again.");
        }
    }

    void Write(Dictionary<string, object> message)
    {
        byte[] data = new UTF8Encoding(false).GetBytes(Json.Write(message) + "\n");
        stream.Write(data, 0, data.Length);
    }

    /// <summary>Connects to the most recently started DIY.CAD window that accepts AI applications.</summary>
    bool Connect(string client)
    {
        string dir = Dir();
        if (!Directory.Exists(dir)) return false;
        var found = new List<Dictionary<string, object>>();
        foreach (string file in Directory.GetFiles(dir, "bridge_*.json"))
        {
            try
            {
                var d = Json.Parse(File.ReadAllText(file, Encoding.UTF8)) as Dictionary<string, object>;
                if (d != null && Json.Str(d, "token") != null && IsRunning(Convert.ToInt32(d["pid"]))) found.Add(d);
            }
            catch (Exception) { }   // the file is being written or has just been deleted
        }
        found.Sort((a, b) => Convert.ToDouble(b["started"]).CompareTo(Convert.ToDouble(a["started"])));
        foreach (var d in found)
        {
            if (TryOpen(Convert.ToInt32(d["port"]), Json.Str(d, "token"), client)) return true;
            Close();
        }
        return false;
    }

    static bool IsRunning(int pid)
    {
        try
        {
            using (var p = Process.GetProcessById(pid)) return true;
        }
        catch (ArgumentException) { return false; }
    }

    bool TryOpen(int port, string token, string client)
    {
        try
        {
            tcp = new TcpClient(AddressFamily.InterNetwork) { NoDelay = true };
            var wait = tcp.BeginConnect(IPAddress.Loopback, port, null, null);
            if (!wait.AsyncWaitHandle.WaitOne(2000)) return false;
            tcp.EndConnect(wait);
            stream = tcp.GetStream();
            stream.WriteTimeout = 30000;
            stream.ReadTimeout = 10000;
            reader = new StreamReader(stream, new UTF8Encoding(false));
            Write(Json.Obj("hello", Proto, "token", token, "client", client.Length > 100 ? client.Substring(0, 100) : client));
            var reply = Json.Parse(reader.ReadLine() ?? "") as Dictionary<string, object>;
            object ok;
            if (reply == null || !reply.TryGetValue("ok", out ok) || !(ok is bool) || !(bool)ok) return false;
            stream.ReadTimeout = ReplyMs;
            return true;
        }
        catch (Exception e)
        {
            if (e is IOException || e is SocketException || e is ArgumentException || e is InvalidOperationException) return false;
            throw;
        }
    }

    /// <summary>Opens DIY.CAD (only if the user has turned the AI connection on) and waits for its window.</summary>
    void StartApp(string client, Func<bool> cancelled)
    {
        if (!Enabled())
            throw new ToolException("The AI connection is turned off in DIY.CAD. Ask the user to open DIY.CAD, choose Tools > AI connection and turn it on, and then try again.");
        string exe = Path.Combine(AppDomain.CurrentDomain.BaseDirectory, "DIY.CAD.exe");
        if (!File.Exists(exe))
            throw new ToolException("DIY.CAD is not running. Ask the user to open it, and then try again.");
        // Started by Explorer so that DIY.CAD, and any unsaved work in it, stays open when the AI application quits
        string explorer = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.Windows), "explorer.exe");
        try
        {
            using (Process.Start(new ProcessStartInfo(explorer, "\"" + exe + "\"") { UseShellExecute = false })) { }
        }
        catch (System.ComponentModel.Win32Exception)
        {
            throw new ToolException("DIY.CAD could not be started. Ask the user to open it, and then try again.");
        }
        var clock = Stopwatch.StartNew();
        while (clock.ElapsedMilliseconds < StartWaitMs && !cancelled())
        {
            Thread.Sleep(400);
            if (Connect(client)) return;
        }
        if (!cancelled())
            throw new ToolException("DIY.CAD was started but did not answer. Ask the user to check its window (a message may be open) and whether Tools > AI connection is turned on, and then try again.");
    }

    static bool Enabled()
    {
        try
        {
            var d = Json.Parse(File.ReadAllText(Path.Combine(Dir(), "state.json"), Encoding.UTF8)) as Dictionary<string, object>;
            object on;
            return d != null && d.TryGetValue("enabled", out on) && on is bool && (bool)on;
        }
        catch (Exception) { return false; }
    }
}
