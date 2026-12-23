// BGRA pixels from light to dark. The output should run from dark to light.
byte[] pixels = [208, 228, 234, 255, 80, 128, 243, 255, 167, 178, 87, 255, 121, 114, 16, 255, 74, 56, 8, 255];
var swatches = Palette.Extract(pixels, 5, default);
string[] expected = ["#08384A", "#107279", "#57B2A7", "#F38050", "#EAE4D0"];
if (!swatches.Select(c => c.Hex).SequenceEqual(expected)) throw new Exception("Expected the five colors in lightness order.");
if (swatches[3].CopyText(3, CopyFormat.Hex) != "#F38050" ||
    swatches[3].CopyText(3, CopyFormat.Rgb) != "rgb(243, 128, 80)" ||
    swatches[3].CopyText(3, CopyFormat.Css) != "--tide-4: #F38050;")
    throw new Exception("Unexpected text for the fourth swatch.");

if (Palette.Extract(pixels, 3, default).Length != 3) throw new Exception("Expected three colors.");
if (Palette.Extract([0, 0, 0, 31], 5, default).Length != 0) throw new Exception("Ignore transparent pixels.");
if (Palette.Extract([0, 128, 255, 255, 0, 128, 255, 255], 5, default).Single().Hex != "#FF8000")
    throw new Exception("A solid fill should give one color.");
try
{
    Palette.Extract(pixels, 5, new CancellationToken(true));
    throw new Exception("Expected cancellation.");
}
catch (OperationCanceledException) { }

Console.WriteLine("PASS · 3/5 colors, HEX, RGB, CSS, transparency, single color and cancellation");
