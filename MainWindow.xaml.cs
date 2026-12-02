using System;
using System.Collections.Generic;
using System.Drawing;
using System.Linq;
using System.Threading;
using System.Threading.Tasks;
using System.Windows;
using System.Windows.Input;
using System.Windows.Media;
using System.Windows.Threading;
using MyStockWidget.Models;
using MyStockWidget.Services;
using Forms = System.Windows.Forms;
using MediaBrush = System.Windows.Media.Brush;
using MediaColor = System.Windows.Media.Color;

namespace MyStockWidget;

public partial class MainWindow : Window
{
    private readonly StorageService _storage = new();
    private readonly TaiwanStockQuoteService _quoteService = new();
    private readonly DispatcherTimer _refreshTimer = new();
    private readonly DispatcherTimer _savePositionTimer = new();
    private readonly SemaphoreSlim _refreshLock = new(1, 1);

    private PortfolioData _portfolio = new();
    private PortfolioSummary? _lastSummary;
    private Forms.NotifyIcon? _trayIcon;
    private bool _isReallyClosing;
    private bool _isInitializing = true;
    private PortfolioWindow? _portfolioWindow;

    private static readonly SolidColorBrush UpBrush = CreateFrozenBrush("#FFFF5C6C");
    private static readonly SolidColorBrush DownBrush = CreateFrozenBrush("#FF34D399");
    private static readonly SolidColorBrush FlatBrush = CreateFrozenBrush("#FF94A3B8");
    private static readonly SolidColorBrush UpBadgeBg = CreateFrozenBrush("#28FF5C6C");
    private static readonly SolidColorBrush DownBadgeBg = CreateFrozenBrush("#2834D399");
    private static readonly SolidColorBrush FlatBadgeBg = CreateFrozenBrush("#1FFFFFFF");
    private static readonly SolidColorBrush LiveDotBrush = CreateFrozenBrush("#FF34D399");
    private static readonly SolidColorBrush LoadingDotBrush = CreateFrozenBrush("#FFFBBF24");
    private static readonly SolidColorBrush ErrorDotBrush = CreateFrozenBrush("#FFF87171");
    private static readonly SolidColorBrush IdleDotBrush = CreateFrozenBrush("#FF64748B");
    private static readonly SolidColorBrush PinActiveBrush = CreateFrozenBrush("#FF60A5FA");
    private static readonly SolidColorBrush PinInactiveBrush = CreateFrozenBrush("#FF64748B");

    public MainWindow()
    {
        InitializeComponent();

        _portfolio = _storage.Load();
        ApplySettingsToUi();
        RestoreWindowPosition();
        InitializeTrayIcon();

        _refreshTimer.Tick += async (_, _) => await RefreshQuotesAsync();
        ConfigureTimer();

        _savePositionTimer.Interval = TimeSpan.FromMilliseconds(400);
        _savePositionTimer.Tick += (_, _) =>
        {
            _savePositionTimer.Stop();
            try
            {
                _storage.Save(_portfolio);
            }
            catch
            {
                // Ignore transient write errors
            }
        };

        Loaded += MainWindow_Loaded;
        _isInitializing = false;
    }

    private async void MainWindow_Loaded(object sender, RoutedEventArgs e)
    {
        if (_portfolio.Holdings.Count == 0)
        {
            SetExpanded(true, save: false);
            RenderSummary(new PortfolioSummary
            {
                Items = new(),
                StatusNote = "尚未設定庫存"
            });
        }
        else
        {
            await RefreshQuotesAsync();
        }
    }

    private static SolidColorBrush CreateFrozenBrush(string hex)
    {
        var brush = new SolidColorBrush((MediaColor)System.Windows.Media.ColorConverter.ConvertFromString(hex));
        brush.Freeze();
        return brush;
    }

    private void ApplySettingsToUi()
    {
        Topmost = _portfolio.Settings.AlwaysOnTop;
        Opacity = Math.Clamp(_portfolio.Settings.WindowOpacity, 0.35, 1.0);
        CtxTopmostItem.IsChecked = Topmost;
        CtxPrivacyItem.IsChecked = _portfolio.Settings.PrivacyMode;

        PinButton.Foreground = Topmost ? PinActiveBrush : PinInactiveBrush;
        PinButton.ToolTip = Topmost ? "固定在最上層（已開啟）" : "固定在最上層（已關閉）";

        PrivacyButton.Foreground = _portfolio.Settings.PrivacyMode ? PinActiveBrush : CreateFrozenBrush("#FFCBD5E1");
        PrivacyButton.ToolTip = _portfolio.Settings.PrivacyMode ? "隱私模式（已開啟，點擊顯示金額）" : "切換隱私模式（隱藏金額）";

        FeeBadgeText.Visibility = _portfolio.Settings.IncludeFeeAndTax ? Visibility.Visible : Visibility.Collapsed;
        SetExpanded(_portfolio.Settings.IsExpanded, save: false);
    }

    private void ConfigureTimer()
    {
        _refreshTimer.Stop();
        var sec = Math.Clamp(_portfolio.Settings.RefreshIntervalSeconds, 5, 300);
        _refreshTimer.Interval = TimeSpan.FromSeconds(sec);
        _refreshTimer.Start();
    }

    private void RestoreWindowPosition()
    {
        var workArea = SystemParameters.WorkArea;
        if (_portfolio.Settings.WindowLeft.HasValue && _portfolio.Settings.WindowTop.HasValue)
        {
            var left = _portfolio.Settings.WindowLeft.Value;
            var top = _portfolio.Settings.WindowTop.Value;

            // Keep inside current virtual screen bounds so it never disappears after display changes
            if (left >= SystemParameters.VirtualScreenLeft - 50 &&
                left <= SystemParameters.VirtualScreenLeft + SystemParameters.VirtualScreenWidth - 100 &&
                top >= SystemParameters.VirtualScreenTop - 10 &&
                top <= SystemParameters.VirtualScreenTop + SystemParameters.VirtualScreenHeight - 40)
            {
                Left = left;
                Top = top;
                return;
            }
        }

        // Default: top-right corner with clean margin
        Left = workArea.Right - Width - 16;
        Top = workArea.Top + 16;
    }

    private void InitializeTrayIcon()
    {
        try
        {
            var menu = new Forms.ContextMenuStrip();
            menu.Items.Add("顯示 / 置頂視窗", null, (_, _) => Dispatcher.Invoke(ShowAndActivate));
            menu.Items.Add("管理庫存與設定", null, (_, _) => Dispatcher.Invoke(() => OpenPortfolioWindow()));
            menu.Items.Add("立即更新報價", null, (_, _) => Dispatcher.Invoke(async () => await RefreshQuotesAsync()));
            menu.Items.Add(new Forms.ToolStripSeparator());
            menu.Items.Add("重置視窗位置", null, (_, _) => Dispatcher.Invoke(ResetPositionToTopRight));
            menu.Items.Add("結束程式", null, (_, _) => Dispatcher.Invoke(ExitApplication));

            _trayIcon = new Forms.NotifyIcon
            {
                Icon = CreateAppTrayIcon(),
                Text = "台股即時損益小工具",
                Visible = true,
                ContextMenuStrip = menu
            };
            _trayIcon.DoubleClick += (_, _) => Dispatcher.Invoke(ShowAndActivate);
        }
        catch
        {
            // Non-fatal if tray icon cannot be created
        }
    }

    private static Icon CreateAppTrayIcon()
    {
        using var bmp = new Bitmap(32, 32);
        using var g = Graphics.FromImage(bmp);
        g.SmoothingMode = System.Drawing.Drawing2D.SmoothingMode.AntiAlias;
        g.Clear(System.Drawing.Color.FromArgb(20, 28, 46));
        using var borderPen = new System.Drawing.Pen(System.Drawing.Color.FromArgb(96, 165, 250), 2f);
        g.DrawRectangle(borderPen, 2, 2, 27, 27);
        using var linePen = new System.Drawing.Pen(System.Drawing.Color.FromArgb(255, 92, 108), 3f);
        g.DrawLines(linePen, new[]
        {
            new System.Drawing.Point(6, 22),
            new System.Drawing.Point(13, 15),
            new System.Drawing.Point(18, 18),
            new System.Drawing.Point(26, 8)
        });
        var hIcon = bmp.GetHicon();
        return System.Drawing.Icon.FromHandle(hIcon);
    }

    private async Task RefreshQuotesAsync()
    {
        if (!await _refreshLock.WaitAsync(0))
        {
            return;
        }

        try
        {
            if (_portfolio.Holdings.Count == 0)
            {
                RenderSummary(new PortfolioSummary
                {
                    Items = new(),
                    StatusNote = "尚未設定庫存"
                });
                return;
            }

            StatusDot.Fill = LoadingDotBrush;
            DetailStatusText.Text = "更新報價中...";

            var holdingsSnapshot = _portfolio.Holdings.ToList();
            var settingsSnapshot = _portfolio.Settings;

            var quotes = await _quoteService.FetchQuotesAsync(holdingsSnapshot);

            // Auto-fill Chinese names & resolved market back into saved portfolio if previously empty
            var metadataUpdated = false;
            foreach (var h in _portfolio.Holdings)
            {
                if (quotes.TryGetValue(h.Symbol, out var q) && q.IsValid)
                {
                    if (string.IsNullOrWhiteSpace(h.Name) && !string.IsNullOrWhiteSpace(q.Name))
                    {
                        h.Name = q.Name;
                        metadataUpdated = true;
                    }
                }
            }
            if (metadataUpdated)
            {
                _storage.Save(_portfolio);
            }

            var items = new List<HoldingSnapshot>(holdingsSnapshot.Count);
            decimal totalMarket = 0m;
            decimal totalCost = 0m;
            decimal totalPrev = 0m;
            decimal totalDayPnl = 0m;
            decimal totalUnrealized = 0m;
            var quotedCount = 0;

            foreach (var h in holdingsSnapshot)
            {
                quotes.TryGetValue(h.Symbol, out var q);
                var snap = HoldingSnapshot.Calculate(h, q, settingsSnapshot);
                items.Add(snap);

                totalCost += snap.CostValue;
                if (snap.HasQuote)
                {
                    quotedCount++;
                    totalMarket += snap.MarketValue;
                    totalPrev += snap.PreviousValue;
                    totalDayPnl += snap.DayPnl;
                    totalUnrealized += snap.TotalPnl;
                }
            }

            var sources = items
                .Where(x => x.HasQuote && !string.IsNullOrWhiteSpace(x.Quote?.Source))
                .Select(x => x.Quote!.Source)
                .Distinct()
                .ToList();

            var sourceLabel = sources.Count > 0 ? string.Join("/", sources) : "無報價";
            var summary = new PortfolioSummary
            {
                Items = items,
                TotalMarketValue = totalMarket,
                TotalCostValue = totalCost,
                TotalPreviousValue = totalPrev,
                TotalDayPnl = totalDayPnl,
                TotalUnrealizedPnl = totalUnrealized,
                QuotedCount = quotedCount,
                UpdatedAt = DateTime.Now,
                StatusNote = quotedCount == items.Count
                    ? $"更新 {DateTime.Now:HH:mm:ss} ({sourceLabel})"
                    : $"已取得 {quotedCount}/{items.Count} 檔 ({DateTime.Now:HH:mm:ss})"
            };

            _lastSummary = summary;
            RenderSummary(summary);
        }
        catch (Exception ex)
        {
            StatusDot.Fill = ErrorDotBrush;
            DetailStatusText.Text = $"報價更新失敗：{ex.Message}";
        }
        finally
        {
            _refreshLock.Release();
        }
    }

    private void RenderSummary(PortfolioSummary summary)
    {
        var privacy = _portfolio.Settings.PrivacyMode;

        if (summary.TotalCount == 0)
        {
            StatusDot.Fill = IdleDotBrush;
            HeaderUpdatedText.Text = "";
            DayPnlText.Text = "點 ✎ 新增庫存";
            DayPnlText.Foreground = FlatBrush;
            DayPctBadge.Background = FlatBadgeBg;
            DayPctText.Text = "0 檔";
            DayPctText.Foreground = FlatBrush;

            TotalPnlText.Text = "--";
            TotalPnlText.Foreground = FlatBrush;
            TotalPctText.Text = "";

            TotalMarketValueText.Text = "--";
            TotalCostValueText.Text = "--";
            DetailStatusText.Text = "尚未設定持股";
            EmptyStatePanel.Visibility = Visibility.Visible;
            HoldingsScrollViewer.Visibility = Visibility.Collapsed;
            HoldingsItemsControl.ItemsSource = null;
            return;
        }

        EmptyStatePanel.Visibility = Visibility.Collapsed;
        HoldingsScrollViewer.Visibility = Visibility.Visible;

        StatusDot.Fill = summary.QuotedCount > 0 ? LiveDotBrush : ErrorDotBrush;
        HeaderUpdatedText.Text = summary.UpdatedAt.ToString("HH:mm:ss");
        DetailStatusText.Text = summary.StatusNote;

        var dayBrush = GetSignBrush(summary.TotalDayPnl);
        DayPnlText.Text = privacy ? "••••" : FormatSignedCurrency(summary.TotalDayPnl);
        DayPnlText.Foreground = dayBrush;
        DayPctBadge.Background = GetSignBadgeBrush(summary.TotalDayPnl);
        DayPctText.Text = FormatSignedPercent(summary.TotalDayPnlPercent);
        DayPctText.Foreground = dayBrush;

        var totalBrush = GetSignBrush(summary.TotalUnrealizedPnl);
        TotalPnlText.Text = privacy ? "••••" : FormatSignedCurrency(summary.TotalUnrealizedPnl);
        TotalPnlText.Foreground = totalBrush;
        TotalPctText.Text = FormatSignedPercent(summary.TotalUnrealizedPnlPercent);
        TotalPctText.Foreground = totalBrush;

        TotalMarketValueText.Text = privacy ? "••••" : $"${summary.TotalMarketValue:N0}";
        TotalCostValueText.Text = privacy ? "••••" : $"${summary.TotalCostValue:N0}";

        var rows = summary.Items.Select(item => new HoldingRowVm(item, privacy)).ToList();
        HoldingsItemsControl.ItemsSource = rows;

        if (_trayIcon is not null)
        {
            var trayText = privacy
                ? $"台股即時損益 {FormatSignedPercent(summary.TotalDayPnlPercent)}"
                : $"今日損益 {FormatSignedCurrency(summary.TotalDayPnl)} ({FormatSignedPercent(summary.TotalDayPnlPercent)})";
            _trayIcon.Text = trayText.Length > 63 ? trayText[..63] : trayText;
        }
    }

    private static MediaBrush GetSignBrush(decimal value)
    {
        if (value > 0) return UpBrush;
        if (value < 0) return DownBrush;
        return FlatBrush;
    }

    private static MediaBrush GetSignBadgeBrush(decimal value)
    {
        if (value > 0) return UpBadgeBg;
        if (value < 0) return DownBadgeBg;
        return FlatBadgeBg;
    }

    private static string FormatSignedCurrency(decimal value)
    {
        var rounded = Math.Round(value, 0, MidpointRounding.AwayFromZero);
        if (rounded > 0) return $"+{rounded:N0}";
        if (rounded < 0) return $"{rounded:N0}";
        return "0";
    }

    private static string FormatSignedPercent(decimal pct)
    {
        if (pct > 0) return $"+{pct:0.00}%";
        if (pct < 0) return $"{pct:0.00}%";
        return "0.00%";
    }

    private void SetExpanded(bool expanded, bool save = true)
    {
        DetailDrawer.Visibility = expanded ? Visibility.Visible : Visibility.Collapsed;
        ExpandButton.Content = expanded ? "▴" : "▾";
        _portfolio.Settings.IsExpanded = expanded;
        if (save)
        {
            _storage.Save(_portfolio);
        }
    }

    private void HeaderBar_MouseLeftButtonDown(object sender, MouseButtonEventArgs e)
    {
        if (e.ClickCount == 2)
        {
            SetExpanded(DetailDrawer.Visibility != Visibility.Visible);
            return;
        }

        if (e.LeftButton == MouseButtonState.Pressed)
        {
            try
            {
                DragMove();
            }
            catch
            {
                // Ignore if mouse was released before DragMove
            }
        }
    }

    private void Window_LocationChanged(object? sender, EventArgs e)
    {
        if (_isInitializing || WindowState != WindowState.Normal) return;
        _portfolio.Settings.WindowLeft = Left;
        _portfolio.Settings.WindowTop = Top;
        _savePositionTimer.Stop();
        _savePositionTimer.Start();
    }

    private void ToggleExpand_Click(object sender, RoutedEventArgs e)
    {
        SetExpanded(DetailDrawer.Visibility != Visibility.Visible);
    }

    private async void RefreshNow_Click(object sender, RoutedEventArgs e)
    {
        await RefreshQuotesAsync();
    }

    private void ToggleTopmost_Click(object sender, RoutedEventArgs e)
    {
        _portfolio.Settings.AlwaysOnTop = !_portfolio.Settings.AlwaysOnTop;
        ApplySettingsToUi();
        _storage.Save(_portfolio);
    }

    private void TogglePrivacy_Click(object sender, RoutedEventArgs e)
    {
        _portfolio.Settings.PrivacyMode = !_portfolio.Settings.PrivacyMode;
        ApplySettingsToUi();
        _storage.Save(_portfolio);
        if (_lastSummary is not null)
        {
            RenderSummary(_lastSummary);
        }
    }

    private void OpenPortfolio_Click(object sender, RoutedEventArgs e)
    {
        OpenPortfolioWindow();
    }

    private void OpenPortfolioWindow()
    {
        if (_portfolioWindow is { IsVisible: true })
        {
            _portfolioWindow.Activate();
            return;
        }

        _portfolioWindow = new PortfolioWindow(_portfolio, _quoteService, _storage.DataFilePath)
        {
            Owner = this
        };

        var saved = _portfolioWindow.ShowDialog();
        _portfolioWindow = null;

        if (saved == true)
        {
            _storage.Save(_portfolio);
            ApplySettingsToUi();
            ConfigureTimer();
            _ = RefreshQuotesAsync();
        }
    }

    private void ResetPosition_Click(object sender, RoutedEventArgs e)
    {
        ResetPositionToTopRight();
    }

    private void ResetPositionToTopRight()
    {
        var workArea = SystemParameters.WorkArea;
        Left = workArea.Right - Width - 16;
        Top = workArea.Top + 16;
        _portfolio.Settings.WindowLeft = Left;
        _portfolio.Settings.WindowTop = Top;
        _storage.Save(_portfolio);
        ShowAndActivate();
    }

    private void MinimizeToTray_Click(object sender, RoutedEventArgs e)
    {
        Hide();
    }

    private void ShowAndActivate()
    {
        Show();
        WindowState = WindowState.Normal;
        Topmost = _portfolio.Settings.AlwaysOnTop;
        Activate();
    }

    private void ExitApp_Click(object sender, RoutedEventArgs e)
    {
        ExitApplication();
    }

    private void ExitApplication()
    {
        _isReallyClosing = true;
        Close();
    }

    private void Window_Closing(object? sender, System.ComponentModel.CancelEventArgs e)
    {
        if (!_isReallyClosing)
        {
            // Close directly when clicking Alt+F4 or taskbar close; tray menu handles hiding
            _isReallyClosing = true;
        }

        _refreshTimer.Stop();
        if (_trayIcon is not null)
        {
            _trayIcon.Visible = false;
            _trayIcon.Dispose();
            _trayIcon = null;
        }
        _quoteService.Dispose();
    }

    private sealed class HoldingRowVm
    {
        public string Symbol { get; }
        public string DisplayName { get; }
        public string SharesDisplay { get; }
        public string PriceDisplay { get; }
        public string DayChangePctDisplay { get; }
        public string AvgCostDisplay { get; }
        public string DayPnlDisplay { get; }
        public string TotalPnlDisplay { get; }
        public MediaBrush DayBrush { get; }
        public MediaBrush TotalBrush { get; }

        public HoldingRowVm(HoldingSnapshot snap, bool privacy)
        {
            Symbol = snap.Symbol;
            DisplayName = snap.DisplayName;

            var shares = snap.Holding.Shares;
            if (shares >= 1000 && shares % 1000 == 0)
            {
                SharesDisplay = $"{shares / 1000:N0} 張 ({shares:N0} 股)";
            }
            else
            {
                SharesDisplay = $"{shares:N0} 股";
            }

            AvgCostDisplay = $"均 {snap.Holding.AverageCost:0.##}";

            if (!snap.HasQuote)
            {
                PriceDisplay = "無報價";
                DayChangePctDisplay = "";
                DayPnlDisplay = "--";
                TotalPnlDisplay = snap.Quote?.ErrorMessage ?? "等待更新";
                DayBrush = FlatBrush;
                TotalBrush = FlatBrush;
                return;
            }

            PriceDisplay = $"{snap.CurrentPrice:0.##}";
            DayChangePctDisplay = FormatSignedPercent(snap.DayChangePercent);
            DayPnlDisplay = privacy ? "••••" : FormatSignedCurrency(snap.DayPnl);
            TotalPnlDisplay = privacy
                ? $"未實現 {FormatSignedPercent(snap.TotalPnlPercent)}"
                : $"{FormatSignedCurrency(snap.TotalPnl)} ({FormatSignedPercent(snap.TotalPnlPercent)})";

            DayBrush = GetSignBrush(snap.DayPnl != 0 ? snap.DayPnl : snap.DayChangePrice);
            TotalBrush = GetSignBrush(snap.TotalPnl);
        }
    }
}
