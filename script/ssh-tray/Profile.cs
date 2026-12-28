using System;
using System.Collections.Generic;
using System.Text.RegularExpressions;

namespace SshTray
{
    // Deliberately small TOML subset: bare tables, booleans, simple strings
    // and string arrays. No shell fragments or arbitrary ssh options.
    sealed class Profile
    {
        public string Name, Host;
        public bool AutoStart, Reconnect = true, Inherit;
        public readonly List<string> Rules = new List<string>();
        readonly HashSet<string> keys = new HashSet<string>();

        public string Arguments
        {
            get
            {
                return "-NTv -o BatchMode=yes -o StrictHostKeyChecking=yes " +
                    "-o ExitOnForwardFailure=yes -o ConnectTimeout=15 " +
                    "-o ServerAliveInterval=15 -o ServerAliveCountMax=3 " +
                    "-o ControlMaster=no -o ControlPath=none -o ForkAfterAuthentication=no " +
                    "-o PermitLocalCommand=no " + string.Join(" ", Rules) + " " + Host;
            }
        }

        static bool Port(string s)
        {
            ushort n;
            return Regex.IsMatch(s, @"^[0-9]{1,5}$") && ushort.TryParse(s, out n) && n > 0;
        }

        void Set(string key, string value)
        {
            if (!keys.Add(key)) throw new FormatException("Duplicate key: " + key);
            if (key == "host")
            {
                if (!Regex.IsMatch(value, "^\"[a-zA-Z0-9_][a-zA-Z0-9_.@-]*\"$"))
                    throw new FormatException("Expected a quoted SSH alias");
                Host = value.Trim('"');
                return;
            }
            if (key == "autostart" || key == "reconnect" || key == "use_ssh_config_forwards")
            {
                if (value != "true" && value != "false") throw new FormatException("Expected true or false");
                if (key == "autostart") AutoStart = value == "true";
                else if (key == "reconnect") Reconnect = value == "true";
                else Inherit = value == "true";
                return;
            }
            string flag = key == "local" ? "-L" : key == "remote" ? "-R" : key == "dynamic" ? "-D" : null;
            if (flag == null) throw new FormatException("Unknown key: " + key);
            if (!Regex.IsMatch(value, "^\\[\\s*(?:\"[^\"\\\\]+\"\\s*(?:,\\s*\"[^\"\\\\]+\"\\s*)*,?\\s*)?\\]$"))
                throw new FormatException("Expected an array of quoted forwards");
            foreach (Match m in Regex.Matches(value, "\"([^\"]+)\""))
            {
                string rule = m.Groups[1].Value;
                string[] parts = rule.Split(':');
                int offset = parts.Length - (flag == "-D" ? 1 : 3);
                if ((offset != 0 && offset != 1) ||
                    (offset == 1 && parts[0] != "127.0.0.1" && parts[0] != "localhost") ||
                    !Port(parts[offset]) || (flag != "-D" &&
                    (!Regex.IsMatch(parts[offset+1], @"^[a-zA-Z0-9_][a-zA-Z0-9_.-]*$") || !Port(parts[offset+2]))))
                    throw new FormatException("Invalid forward or non-loopback bind: " + rule);
                if (offset == 0) rule = "127.0.0.1:" + rule;
                Rules.Add(flag + " " + rule);
            }
        }

        public static Dictionary<string, Profile> Parse(string text)
        {
            var result = new Dictionary<string, Profile>(StringComparer.OrdinalIgnoreCase);
            Profile current = null;
            int number = 0;
            string pending = "";
            foreach (string raw in text.Split('\n'))
            {
                number++;
                string line = raw.Split('#')[0].Trim();
                if (line.Length == 0) continue;
                line = pending + line;
                var section = Regex.Match(line, @"^\[([a-zA-Z0-9_-]+)\]$");
                if (section.Success)
                {
                    current = new Profile { Name = section.Groups[1].Value };
                    if (result.ContainsKey(current.Name)) throw new FormatException("Duplicate profile: " + current.Name);
                    result.Add(current.Name, current);
                    continue;
                }
                int eq = line.IndexOf('=');
                if (current == null || eq < 1) throw new FormatException("Invalid line " + number);
                string value = line.Substring(eq + 1).Trim();
                if (value.StartsWith("[") && !value.EndsWith("]")) { pending = line + " "; continue; }
                pending = "";
                try { current.Set(line.Substring(0, eq).Trim(), value); }
                catch (FormatException e) { throw new FormatException("Line " + number + ": " + e.Message); }
            }
            if (pending.Length > 0 || result.Count == 0) throw new FormatException("Incomplete or empty config");
            foreach (Profile p in result.Values)
                if (p.Host == null || (p.Rules.Count == 0 && !p.Inherit))
                    throw new FormatException(p.Name + ": missing host or forwarding rules");
            return result;
        }
    }
}
