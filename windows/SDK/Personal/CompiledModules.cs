using System;
using System.Collections.Generic;
using System.Linq;

namespace NotchBase.Personal;

/// <summary>The only assembly inspected is this compile-time project reference.</summary>
public static class CompiledModules
{
    public static IEnumerable<Type> Types =>
        typeof(CompiledModules).Assembly.ExportedTypes.OrderBy(t => t.FullName, StringComparer.Ordinal);
}
