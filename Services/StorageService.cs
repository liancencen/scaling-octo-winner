using System;
using System.IO;
using System.Text.Encodings.Web;
using System.Text.Json;
using MyStockWidget.Models;

namespace MyStockWidget.Services;

public sealed class StorageService
{
    private static readonly JsonSerializerOptions JsonOptions = new()
    {
        WriteIndented = true,
        PropertyNameCaseInsensitive = true,
        Encoder = JavaScriptEncoder.UnsafeRelaxedJsonEscaping
    };

    public string DataFilePath { get; }

    public StorageService()
    {
        var baseDir = ResolveDataDirectory();
        DataFilePath = Path.Combine(baseDir, "portfolio.json");
    }

    private static string ResolveDataDirectory()
    {
        var dir = new DirectoryInfo(AppContext.BaseDirectory);
        // When running from bin\Debug\net10.0-windows or bin\Release\..., keep portfolio.json in the project root
        for (var i = 0; i < 5 && dir is not null; i++)
        {
            if (File.Exists(Path.Combine(dir.FullName, "MyStockWidget.csproj")))
            {
                return dir.FullName;
            }
            dir = dir.Parent;
        }
        return AppContext.BaseDirectory;
    }

    public PortfolioData Load()
    {
        try
        {
            if (File.Exists(DataFilePath))
            {
                var json = File.ReadAllText(DataFilePath);
                var data = JsonSerializer.Deserialize<PortfolioData>(json, JsonOptions);
                if (data is not null)
                {
                    data.Holdings ??= new();
                    data.Settings ??= new();
                    Normalize(data);
                    return data;
                }
            }
        }
        catch
        {
            // Fall through to default portfolio if file is corrupted
        }

        var initial = new PortfolioData();
        Save(initial);
        return initial;
    }

    public void Save(PortfolioData data)
    {
        Normalize(data);
        var directory = Path.GetDirectoryName(DataFilePath);
        if (!string.IsNullOrWhiteSpace(directory))
        {
            Directory.CreateDirectory(directory);
        }

        var tempPath = DataFilePath + ".tmp";
        var json = JsonSerializer.Serialize(data, JsonOptions);
        File.WriteAllText(tempPath, json);
        File.Move(tempPath, DataFilePath, overwrite: true);
    }

    private static void Normalize(PortfolioData data)
    {
        data.Settings.RefreshIntervalSeconds = Math.Clamp(data.Settings.RefreshIntervalSeconds, 5, 300);
        data.Settings.WindowOpacity = Math.Clamp(data.Settings.WindowOpacity, 0.35, 1.0);
        if (data.Settings.FeeDiscount <= 0 || data.Settings.FeeDiscount > 1)
        {
            data.Settings.FeeDiscount = 0.6m;
        }

        foreach (var h in data.Holdings)
        {
            h.Symbol = (h.Symbol ?? string.Empty).Trim().ToUpperInvariant();
            h.Name = (h.Name ?? string.Empty).Trim();
            h.Market = string.IsNullOrWhiteSpace(h.Market) ? "AUTO" : h.Market.Trim().ToUpperInvariant();
            if (string.IsNullOrWhiteSpace(h.Id))
            {
                h.Id = Guid.NewGuid().ToString("N");
            }
        }
    }
}
