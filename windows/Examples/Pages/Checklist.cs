using System;
using System.Collections.Generic;
using System.Linq;

internal sealed record TaskRow(string Text, bool Done = false);

internal sealed record Checklist(TaskRow[] Items, bool FinishedOnce = false)
{
    // Edit only this list to change the picker, row count and saved choices. First is the default.
    public static readonly int[] PageSizes = [2, 4, 6];
    public static int PageSize(string? value) => PageSizes.FirstOrDefault(n => n.ToString() == value, PageSizes[0]);
    public static string? StoreSize(int size) => size == PageSizes[0] ? null : size.ToString();

    // Store the completion flag and all rows in one WriteList. Only adding tasks starts another batch.
    public static Checklist Load(IReadOnlyList<string> saved) => new(
        [.. saved.Skip(1).Where(s => s.Length > 1).Select(s => new TaskRow(s[1..], s[0] == '+'))],
        saved.FirstOrDefault() == "finished");

    public string[] Encode() => Items.Length == 0 ? [] :
        [FinishedOnce ? "finished" : "open", .. Items.Select(item => (item.Done ? "+" : "-") + item.Text)];

    public int Pages(int size) => (Items.Length + size - 1) / size;
    public int Remaining => Items.Count(item => !item.Done);
    public Checklist ClearDone() => this with { Items = [.. Items.Where(item => !item.Done)] };

    public Checklist Mark(int index, bool done)
    {
        var next = Items.ToArray();
        next[index] = next[index] with { Done = done };
        return new(next, FinishedOnce || next.All(item => item.Done));
    }

    public Checklist? Add(string text)
    {
        var lines = text.ReplaceLineEndings("\n").Split('\n', StringSplitOptions.TrimEntries | StringSplitOptions.RemoveEmptyEntries);
        if (lines.Length == 0 || Items.Length + lines.Length > 100 || lines.Any(s => s.Length > 200)) return null;
        return new([.. Items, .. lines.Select(s => new TaskRow(s))]);
    }
}
