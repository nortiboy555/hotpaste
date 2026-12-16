using System;
using System.Collections.Generic;
using System.IO;
using System.Linq;
using System.Reflection;
using System.Reflection.Metadata;
using System.Reflection.Metadata.Ecma335;
using System.Reflection.PortableExecutable;

// Usage: ExeInspect <path-to-exe>. Reads metadata only, never loads or runs the inspected code.
internal static class Program
{
    private static int Main(string[] args)
    {
        using (var stream = File.OpenRead(args[0]))
        using (var pe = new PEReader(stream))
        {
            var md = pe.GetMetadataReader();
            int exitCode = 0;

            Console.WriteLine("ASSEMBLY REFERENCES");
            foreach (var h in md.AssemblyReferences)
                Console.WriteLine("  " + md.GetString(md.GetAssemblyReference(h).Name));

            Console.WriteLine("EXTERNAL TYPES USED");
            var types = new SortedSet<string>();
            foreach (var h in md.TypeReferences)
            {
                var t = md.GetTypeReference(h);
                var ns = md.GetString(t.Namespace);
                if (ns.Length > 0) types.Add(ns + "." + md.GetString(t.Name));
            }
            foreach (var t in types) Console.WriteLine("  " + t);

            // Anything that could send data out, start programs or load code at run time.
            string[] forbidden =
            {
                "System.Net", "System.Web", "System.ServiceModel", "System.Management", "System.CodeDom", "Microsoft.CSharp",
                "System.Diagnostics.Process", "System.Reflection.Emit", "System.Runtime.Remoting", "System.Runtime.Loader",
                "System.IO.Pipes", "System.Messaging", "System.DirectoryServices",
            };
            var hits = types.Where(t => forbidden.Any(f => t == f || t.StartsWith(f + ".") || t.StartsWith(f + "`"))).ToList();
            Console.WriteLine("FORBIDDEN TYPES: " + (hits.Count == 0 ? "none" : string.Join(", ", hits)));

            // Reflection is fine for reading the exe's own resources; loading or invoking code is not.
            Console.WriteLine("REFLECTION / RUNTIME MEMBERS CALLED");
            string[] watched = { "System.Reflection.Assembly", "System.AppDomain", "System.Activator", "System.Type", "System.Reflection.MethodBase", "System.Reflection.MethodInfo" };
            string[] forbiddenMembers =
            {
                "System.Reflection.Assembly::Load", "System.Reflection.Assembly::LoadFrom", "System.Reflection.Assembly::LoadFile",
                "System.Reflection.Assembly::UnsafeLoadFrom", "System.Reflection.Assembly::CreateInstance", "System.AppDomain::Load",
                "System.AppDomain::ExecuteAssembly", "System.AppDomain::CreateInstance", "System.Activator::CreateInstance",
                "System.Type::GetType", "System.Type::InvokeMember", "System.Reflection.MethodBase::Invoke", "System.Reflection.MethodInfo::Invoke",
            };
            var memberHits = new List<string>();
            int shown = 0;
            foreach (var h in md.MemberReferences)
            {
                var member = md.GetMemberReference(h);
                if (member.Parent.Kind != HandleKind.TypeReference) continue;
                var parent = md.GetTypeReference((TypeReferenceHandle)member.Parent);
                var full = md.GetString(parent.Namespace) + "." + md.GetString(parent.Name) + "::" + md.GetString(member.Name);
                if (!watched.Any(w => full.StartsWith(w + "::"))) continue;
                Console.WriteLine("  " + full);
                shown++;
                if (forbiddenMembers.Contains(full)) memberHits.Add(full);
            }
            if (shown == 0) Console.WriteLine("  (none)");
            Console.WriteLine("FORBIDDEN MEMBERS (code loading / dynamic invoke): " + (memberHits.Count == 0 ? "none" : string.Join(", ", memberHits)));
            if (memberHits.Count > 0) exitCode = 1;

            string[] forbiddenDlls = { "ws2_32", "wininet", "winhttp", "urlmon", "wsock32", "dnsapi", "iphlpapi", "advapi32", "shell32", "ole32" };

            Console.WriteLine("NATIVE FUNCTIONS (P/Invoke)");
            var imports = new SortedSet<string>();
            foreach (var h in md.MethodDefinitions)
            {
                var method = md.GetMethodDefinition(h);
                if ((method.Attributes & MethodAttributes.PinvokeImpl) == 0) continue;
                var import = method.GetImport();
                var module = md.GetString(md.GetModuleReference(import.Module).Name);
                var name = import.Name.IsNil ? md.GetString(method.Name) : md.GetString(import.Name);
                imports.Add(module.ToLowerInvariant() + "!" + name);
            }
            foreach (var i in imports) Console.WriteLine("  " + i);
            var dllHits = imports.Where(i => forbiddenDlls.Any(d => i.StartsWith(d + ".dll!") || i.StartsWith(d + "!"))).ToList();
            Console.WriteLine("FORBIDDEN NATIVE LIBRARIES: " + (dllHits.Count == 0 ? "none" : string.Join(", ", dllHits)));
            if (hits.Count > 0 || dllHits.Count > 0) exitCode = 1;

            Console.WriteLine("STRING LITERALS THAT LOOK LIKE ADDRESSES");
            int found = 0;
            for (var h = MetadataTokens.UserStringHandle(1); !h.IsNil; h = md.GetNextHandle(h))
            {
                var s = md.GetUserString(h);
                if (s.Contains("://") || s.Contains("www.") || s.StartsWith("\\\\"))
                {
                    Console.WriteLine("  " + s);
                    found++;
                }
            }
            if (found == 0) Console.WriteLine("  (none)");
            else exitCode = 1;
            return exitCode;
        }
    }
}
