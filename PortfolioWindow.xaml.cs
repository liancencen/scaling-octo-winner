using System;
using System.Collections.Generic;
using System.Collections.ObjectModel;
using System.Globalization;
using System.Linq;
using System.Windows;
using System.Windows.Controls;
using MyStockWidget.Models;
using MyStockWidget.Services;

namespace MyStockWidget;

public partial class PortfolioWindow : Window
{
    private readonly PortfolioData _targetPortfolio;
    private readonly TaiwanStockQuoteService _quoteService;
    private readonly ObservableCollection<EditableHoldingRow> _rows = new();
    private EditableHoldingRow? _editingRow;

    public PortfolioWindow(PortfolioData portfolio, TaiwanStockQuoteService quoteService, string dataFilePath)
    {
        InitializeComponent();

        _targetPortfolio = portfolio;
        _quoteService = quoteService;
        DataPathText.Text = $"儲存路徑：{dataFilePath}";

        foreach (var h in portfolio.Holdings)
        {
            _rows.Add(new EditableHoldingRow(new StockHolding
            {
                Id = h.Id,
                Symbol = h.Symbol,
                Name = h.Name,
                Market = h.Market,
                Shares = h.Shares,
                AverageCost = h.AverageCost,
                IsEtf = h.IsEtf
            }));
        }

        HoldingsDataGrid.ItemsSource = _rows;
        LoadSettings(portfolio.Settings);
        UpdateCountLabel();
        UpdateSharesPreview();
    }

    private void LoadSettings(AppSettings settings)
    {
        var matchedInterval = false;
        foreach (ComboBoxItem item in IntervalComboBox.Items)
        {
            if (int.TryParse(item.Tag?.ToString(), out var sec) && sec == settings.RefreshIntervalSeconds)
            {
                IntervalComboBox.SelectedItem = item;
                matchedInterval = true;
                break;
            }
        }
        if (!matchedInterval)
        {
            IntervalComboBox.SelectedIndex = 1; // 10s
        }

        OpacitySlider.Value = Math.Clamp(settings.WindowOpacity, 0.4, 1.0);
        OpacityValueText.Text = $"{Math.Round(OpacitySlider.Value * 100):0}%";
        AlwaysOnTopCheckBox.IsChecked = settings.AlwaysOnTop;

        IncludeFeeCheckBox.IsChecked = settings.IncludeFeeAndTax;
        FeeDiscountTextBox.Text = settings.FeeDiscount.ToString("0.###", CultureInfo.InvariantCulture);
        MinFeeTextBox.Text = settings.MinFee.ToString("0.##", CultureInfo.InvariantCulture);
        UpdateFeeInputState();
    }

    private void UpdateFeeInputState()
    {
        var enabled = IncludeFeeCheckBox.IsChecked == true;
        FeeDiscountTextBox.IsEnabled = enabled;
        MinFeeTextBox.IsEnabled = enabled;
    }

    private void UpdateCountLabel()
    {
        var totalCost = _rows.Sum(r => r.Model.Shares * r.Model.AverageCost);
        HoldingsCountText.Text = $"目前庫存（{_rows.Count} 檔 · 總成本 ${totalCost:N0}） · 點擊清單任一列可修改";
    }

    private void SymbolTextBox_TextChanged(object sender, TextChangedEventArgs e)
    {
        if (_editingRow is null)
        {
            IsEtfCheckBox.IsChecked = StockHolding.GuessIsEtf(SymbolTextBox.Text);
        }
    }

    private void QuantityTextBox_TextChanged(object sender, TextChangedEventArgs e)
    {
        UpdateSharesPreview();
    }

    private void UnitComboBox_SelectionChanged(object sender, SelectionChangedEventArgs e)
    {
        UpdateSharesPreview();
    }

    private void UpdateSharesPreview()
    {
        if (SharesPreviewText is null || QuantityTextBox is null || UnitComboBox is null) return;
        if (TryComputeShares(out var shares))
        {
            SharesPreviewText.Text = $"= {shares:N0} 股";
        }
        else
        {
            SharesPreviewText.Text = "= 0 股";
        }
    }

    private bool TryComputeShares(out decimal shares)
    {
        shares = 0m;
        if (!decimal.TryParse(QuantityTextBox.Text.Trim(), NumberStyles.Any, CultureInfo.InvariantCulture, out var qty) || qty <= 0)
        {
            return false;
        }

        var unitTag = (UnitComboBox.SelectedItem as ComboBoxItem)?.Tag?.ToString() ?? "LOT";
        shares = unitTag == "LOT" ? qty * 1000m : qty;
        return shares > 0;
    }

    private async void LookupButton_Click(object sender, RoutedEventArgs e)
    {
        var symbol = SymbolTextBox.Text.Trim().ToUpperInvariant();
        if (string.IsNullOrWhiteSpace(symbol))
        {
            LookupStatusText.Text = "請先輸入股票代號（例如 2330、0050、00878）。";
            return;
        }

        LookupButton.IsEnabled = false;
        LookupStatusText.Text = $"正在查詢 {symbol} 即時報價...";
        try
        {
            var market = (MarketComboBox.SelectedItem as ComboBoxItem)?.Tag?.ToString() ?? "AUTO";
            var quote = await _quoteService.LookupSingleAsync(symbol, market);
            if (quote is { IsValid: true })
            {
                if (!string.IsNullOrWhiteSpace(quote.Name))
                {
                    NameTextBox.Text = quote.Name;
                }

                SelectMarketTag(quote.Market is "TSE" or "OTC" ? quote.Market : "AUTO");
                IsEtfCheckBox.IsChecked = StockHolding.GuessIsEtf(symbol);

                var diff = quote.CurrentPrice - quote.PreviousClose;
                var sign = diff > 0 ? "+" : "";
                LookupStatusText.Text = $"已查到：{quote.Symbol} {quote.Name}（{quote.Market}）現價 {quote.CurrentPrice:0.##}（{sign}{diff:0.##} / 昨收 {quote.PreviousClose:0.##}）[{quote.Source}]";
            }
            else
            {
                LookupStatusText.Text = $"查無 {symbol} 的即時報價，請確認代號是否正確或稍後再試。";
            }
        }
        catch (Exception ex)
        {
            LookupStatusText.Text = $"查詢失敗：{ex.Message}";
        }
        finally
        {
            LookupButton.IsEnabled = true;
        }
    }

    private void SelectMarketTag(string marketTag)
    {
        foreach (ComboBoxItem item in MarketComboBox.Items)
        {
            if (string.Equals(item.Tag?.ToString(), marketTag, StringComparison.OrdinalIgnoreCase))
            {
                MarketComboBox.SelectedItem = item;
                return;
            }
        }
        MarketComboBox.SelectedIndex = 0;
    }

    private void AddOrUpdateButton_Click(object sender, RoutedEventArgs e)
    {
        var symbol = SymbolTextBox.Text.Trim().ToUpperInvariant();
        if (string.IsNullOrWhiteSpace(symbol))
        {
            System.Windows.MessageBox.Show(this, "請輸入股票代號（例如 2330、0050）。", "欄位未填寫", MessageBoxButton.OK, MessageBoxImage.Warning);
            SymbolTextBox.Focus();
            return;
        }

        if (!TryComputeShares(out var shares))
        {
            System.Windows.MessageBox.Show(this, "請輸入大於 0 的持有數量。", "數量格式錯誤", MessageBoxButton.OK, MessageBoxImage.Warning);
            QuantityTextBox.Focus();
            return;
        }

        if (!decimal.TryParse(CostTextBox.Text.Trim(), NumberStyles.Any, CultureInfo.InvariantCulture, out var avgCost) || avgCost <= 0)
        {
            System.Windows.MessageBox.Show(this, "請輸入大於 0 的每股平均成本。", "成本格式錯誤", MessageBoxButton.OK, MessageBoxImage.Warning);
            CostTextBox.Focus();
            return;
        }

        var name = NameTextBox.Text.Trim();
        var market = (MarketComboBox.SelectedItem as ComboBoxItem)?.Tag?.ToString() ?? "AUTO";
        var isEtf = IsEtfCheckBox.IsChecked == true;

        if (_editingRow is not null)
        {
            _editingRow.Model.Symbol = symbol;
            _editingRow.Model.Name = name;
            _editingRow.Model.Market = market;
            _editingRow.Model.Shares = shares;
            _editingRow.Model.AverageCost = avgCost;
            _editingRow.Model.IsEtf = isEtf;

            var idx = _rows.IndexOf(_editingRow);
            if (idx >= 0)
            {
                _rows[idx] = new EditableHoldingRow(_editingRow.Model);
            }
            LookupStatusText.Text = $"已更新持股：{symbol}（{shares:N0} 股，均價 {avgCost:0.##}）";
        }
        else
        {
            // Check if the same symbol already exists and offer weighted average merge
            var existing = _rows.FirstOrDefault(r => string.Equals(r.Model.Symbol, symbol, StringComparison.OrdinalIgnoreCase));
            if (existing is not null)
            {
                var choice = System.Windows.MessageBox.Show(
                    this,
                    $"清單中已有 {symbol}（{existing.Model.Shares:N0} 股，均價 {existing.Model.AverageCost:0.##}）。\n\n選擇「是」：自動加權合併股數與平均成本\n選擇「否」：分開新增為另一筆庫存",
                    "偵測到相同股票代號",
                    MessageBoxButton.YesNoCancel,
                    MessageBoxImage.Question);

                if (choice == MessageBoxResult.Cancel)
                {
                    return;
                }

                if (choice == MessageBoxResult.Yes)
                {
                    var totalShares = existing.Model.Shares + shares;
                    var totalCost = (existing.Model.Shares * existing.Model.AverageCost) + (shares * avgCost);
                    existing.Model.Shares = totalShares;
                    existing.Model.AverageCost = Math.Round(totalCost / totalShares, 4);
                    if (!string.IsNullOrWhiteSpace(name)) existing.Model.Name = name;
                    if (market != "AUTO") existing.Model.Market = market;
                    existing.Model.IsEtf = isEtf;

                    var idx = _rows.IndexOf(existing);
                    if (idx >= 0)
                    {
                        _rows[idx] = new EditableHoldingRow(existing.Model);
                    }
                    LookupStatusText.Text = $"已合併持股：{symbol}（共 {totalShares:N0} 股，新均價 {existing.Model.AverageCost:0.##}）";
                    ClearForm();
                    UpdateCountLabel();
                    return;
                }
            }

            var newModel = new StockHolding
            {
                Symbol = symbol,
                Name = name,
                Market = market,
                Shares = shares,
                AverageCost = avgCost,
                IsEtf = isEtf
            };
            _rows.Add(new EditableHoldingRow(newModel));
            LookupStatusText.Text = $"已新增持股：{symbol}（{shares:N0} 股，均價 {avgCost:0.##}）";
        }

        ClearForm();
        UpdateCountLabel();
    }

    private void ClearFormButton_Click(object sender, RoutedEventArgs e)
    {
        ClearForm();
    }

    private void ClearForm()
    {
        _editingRow = null;
        HoldingsDataGrid.SelectedItem = null;
        SymbolTextBox.Text = string.Empty;
        NameTextBox.Text = string.Empty;
        QuantityTextBox.Text = string.Empty;
        CostTextBox.Text = string.Empty;
        MarketComboBox.SelectedIndex = 0;
        UnitComboBox.SelectedIndex = 0;
        IsEtfCheckBox.IsChecked = false;
        AddOrUpdateButton.Content = "＋ 新增持股";
        DeleteSelectedButton.IsEnabled = false;
        UpdateSharesPreview();
    }

    private void HoldingsDataGrid_SelectionChanged(object sender, SelectionChangedEventArgs e)
    {
        if (HoldingsDataGrid.SelectedItem is not EditableHoldingRow row)
        {
            DeleteSelectedButton.IsEnabled = false;
            return;
        }

        _editingRow = row;
        DeleteSelectedButton.IsEnabled = true;

        SymbolTextBox.Text = row.Model.Symbol;
        NameTextBox.Text = row.Model.Name;
        SelectMarketTag(row.Model.Market);
        IsEtfCheckBox.IsChecked = row.Model.IsEtf;

        if (row.Model.Shares >= 1000 && row.Model.Shares % 1000 == 0)
        {
            UnitComboBox.SelectedIndex = 0; // LOT
            QuantityTextBox.Text = (row.Model.Shares / 1000m).ToString("0.####", CultureInfo.InvariantCulture);
        }
        else
        {
            UnitComboBox.SelectedIndex = 1; // SHARE
            QuantityTextBox.Text = row.Model.Shares.ToString("0.####", CultureInfo.InvariantCulture);
        }

        CostTextBox.Text = row.Model.AverageCost.ToString("0.####", CultureInfo.InvariantCulture);
        AddOrUpdateButton.Content = "✓ 更新持股";
        UpdateSharesPreview();
    }

    private void DeleteSelectedButton_Click(object sender, RoutedEventArgs e)
    {
        if (HoldingsDataGrid.SelectedItem is not EditableHoldingRow row)
        {
            return;
        }

        var confirm = System.Windows.MessageBox.Show(
            this,
            $"確定要刪除 {row.Symbol} {row.NameDisplay}（{row.SharesDisplay}）嗎？",
            "確認刪除",
            MessageBoxButton.YesNo,
            MessageBoxImage.Question);

        if (confirm == MessageBoxResult.Yes)
        {
            _rows.Remove(row);
            ClearForm();
            UpdateCountLabel();
        }
    }

    private void OpacitySlider_ValueChanged(object sender, RoutedPropertyChangedEventArgs<double> e)
    {
        if (OpacityValueText is not null)
        {
            OpacityValueText.Text = $"{Math.Round(OpacitySlider.Value * 100):0}%";
        }
    }

    private void IncludeFeeCheckBox_Changed(object sender, RoutedEventArgs e)
    {
        UpdateFeeInputState();
    }

    private void SaveButton_Click(object sender, RoutedEventArgs e)
    {
        if (!string.IsNullOrWhiteSpace(SymbolTextBox.Text) &&
            !string.IsNullOrWhiteSpace(QuantityTextBox.Text) &&
            !string.IsNullOrWhiteSpace(CostTextBox.Text))
        {
            var actionLabel = _editingRow is null ? "新增至清單" : "更新該筆持股";
            var prompt = System.Windows.MessageBox.Show(
                this,
                $"上方表單還有尚未套用的持股資料（{SymbolTextBox.Text.Trim().ToUpperInvariant()}），要先{actionLabel}再儲存嗎？",
                "表單尚有未套用資料",
                MessageBoxButton.YesNoCancel,
                MessageBoxImage.Question);

            if (prompt == MessageBoxResult.Cancel)
            {
                return;
            }
            if (prompt == MessageBoxResult.Yes)
            {
                AddOrUpdateButton_Click(sender, e);
                if (!string.IsNullOrWhiteSpace(SymbolTextBox.Text))
                {
                    // Validation failed inside AddOrUpdateButton_Click
                    return;
                }
            }
        }

        var intervalSec = 10;
        if (IntervalComboBox.SelectedItem is ComboBoxItem intervalItem &&
            int.TryParse(intervalItem.Tag?.ToString(), out var parsedSec))
        {
            intervalSec = parsedSec;
        }

        var feeDiscount = _targetPortfolio.Settings.FeeDiscount;
        if (IncludeFeeCheckBox.IsChecked == true)
        {
            if (!decimal.TryParse(FeeDiscountTextBox.Text.Trim(), NumberStyles.Any, CultureInfo.InvariantCulture, out feeDiscount) ||
                feeDiscount <= 0 || feeDiscount > 1)
            {
                System.Windows.MessageBox.Show(this, "手續費折數請輸入介於 0.01 到 1 之間的數值（例如 0.6 代表 6 折）。", "設定格式錯誤", MessageBoxButton.OK, MessageBoxImage.Warning);
                FeeDiscountTextBox.Focus();
                return;
            }
        }

        var minFee = _targetPortfolio.Settings.MinFee;
        if (IncludeFeeCheckBox.IsChecked == true)
        {
            if (!decimal.TryParse(MinFeeTextBox.Text.Trim(), NumberStyles.Any, CultureInfo.InvariantCulture, out minFee) || minFee < 0)
            {
                System.Windows.MessageBox.Show(this, "最低手續費請輸入大於或等於 0 的數字（常見為 20 或 1）。", "設定格式錯誤", MessageBoxButton.OK, MessageBoxImage.Warning);
                MinFeeTextBox.Focus();
                return;
            }
        }

        _targetPortfolio.Holdings = _rows.Select(r => r.Model).ToList();
        _targetPortfolio.Settings.RefreshIntervalSeconds = intervalSec;
        _targetPortfolio.Settings.WindowOpacity = Math.Clamp(OpacitySlider.Value, 0.4, 1.0);
        _targetPortfolio.Settings.AlwaysOnTop = AlwaysOnTopCheckBox.IsChecked == true;
        _targetPortfolio.Settings.IncludeFeeAndTax = IncludeFeeCheckBox.IsChecked == true;
        _targetPortfolio.Settings.FeeDiscount = feeDiscount;
        _targetPortfolio.Settings.MinFee = minFee;

        DialogResult = true;
        Close();
    }

    private void CancelButton_Click(object sender, RoutedEventArgs e)
    {
        DialogResult = false;
        Close();
    }

    private sealed class EditableHoldingRow
    {
        public StockHolding Model { get; }

        public string Symbol => Model.Symbol;
        public string NameDisplay => string.IsNullOrWhiteSpace(Model.Name) ? "(自動帶入)" : Model.Name;
        public string MarketDisplay => Model.Market switch
        {
            "TSE" => "上市",
            "OTC" => "上櫃",
            _ => "自動"
        };
        public string SharesDisplay => Model.Shares >= 1000 && Model.Shares % 1000 == 0
            ? $"{Model.Shares / 1000:N0} 張 ({Model.Shares:N0})"
            : $"{Model.Shares:N0} 股";
        public string CostDisplay => $"{Model.AverageCost:0.##}";
        public string TotalCostDisplay => $"${Model.Shares * Model.AverageCost:N0}";
        public string TypeDisplay => Model.IsEtf ? "ETF" : "個股";

        public EditableHoldingRow(StockHolding model)
        {
            Model = model;
        }
    }
}
