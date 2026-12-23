function Show-AuditReview([string]$selected){
    $files=@(Get-ChildItem -LiteralPath "$root\Reports" -Directory -ErrorAction SilentlyContinue |
        Where-Object {Test-Path -LiteralPath "$($_.FullName)\report.json"} | Sort-Object LastWriteTime -Descending)
    if(!$files.Count){[void][Windows.MessageBox]::Show('Build with Sandbox testing enabled to generate your first report.','Portablez');return}
    [xml]$view=@'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" Title="Portablez  /  Audit reports" Width="905" Height="645" MinWidth="780" MinHeight="540" WindowStartupLocation="CenterOwner" Background="#F5F7FA" Foreground="#14283C" FontFamily="Segoe UI" FontSize="14">
 <DockPanel Margin="22">
  <StackPanel DockPanel.Dock="Top">
   <DockPanel>
    <Button Name="Files" DockPanel.Dock="Right" Padding="16,7" Content="Report folder" Margin="12,0,0,0"/>
    <ComboBox Name="Runs" Padding="9,6" VerticalContentAlignment="Center"/>
   </DockPanel>
   <Border Background="#10263B" CornerRadius="8" Margin="0,16,0,14" Padding="18,13">
    <StackPanel>
     <TextBlock Name="Verdict" Foreground="#E6F3FF" FontSize="17" FontWeight="SemiBold"/>
     <TextBlock Name="Summary" Foreground="#58E3BA" FontSize="16" Margin="0,6,0,0"/>
     <TextBlock Name="Checks" Foreground="White" FontSize="13" Margin="0,6,0,0" TextWrapping="Wrap"/>
    </StackPanel>
   </Border>
   <DockPanel Margin="0,0,0,12">
    <ComboBox Name="Phase" DockPanel.Dock="Left" Width="165" SelectedIndex="0" Padding="8,6" Margin="0,0,12,0">
     <ComboBoxItem>After exit</ComboBoxItem><ComboBoxItem>While open</ComboBoxItem><ComboBoxItem>Inside Data</ComboBoxItem>
    </ComboBox>
    <TextBlock Text="Filter paths" DockPanel.Dock="Left" VerticalAlignment="Center" Margin="0,0,8,0"/>
    <TextBox Name="Filter" Padding="7,5"/>
   </DockPanel>
  </StackPanel>
  <TextBlock DockPanel.Dock="Bottom" Margin="0,12,0,0" TextWrapping="Wrap" Foreground="#48637B" Text="Each mark indicates a changed path or a file in Data. Windows background activity is included. Snapshots may miss temporary writes. Select a row and press Ctrl+C to copy."/>
  <DataGrid Name="Rows" IsReadOnly="True" CanUserReorderColumns="False" AutoGenerateColumns="False" Background="White" AlternatingRowBackground="#EFF5F8" RowHeaderWidth="0" GridLinesVisibility="None" BorderBrush="#D3DEE9" RowHeight="27" ColumnHeaderHeight="32" FontSize="13">
   <DataGrid.Columns>
    <DataGridTextColumn Header="Portable" Width="75" Binding="{Binding Portable}"/>
    <DataGridTextColumn Header="Moved" Width="65" Binding="{Binding Moved}"/>
    <DataGridTextColumn Header="Raw" Width="55" Binding="{Binding Raw}"/>
    <DataGridTextColumn Header="Path" Width="SizeToCells" MinWidth="580" Binding="{Binding Path}"/>
   </DataGrid.Columns>
  </DataGrid>
 </DockPanel>
</Window>
'@
    $dialog=[Windows.Markup.XamlReader]::Load([Xml.XmlNodeReader]::new($view))
    if(!$SmokeTest){$dialog.Owner=$window}
    $review=@{}
    foreach($n in $view.SelectNodes('//*[@Name]')){$review[$n.GetAttribute('Name')]=$dialog.FindName($n.GetAttribute('Name'))}
    $index=0
    foreach($f in $files){
        if($f.FullName -eq $selected){$index=$review.Runs.Items.Count}
        [void]$review.Runs.Items.Add($f.Name)
    }
    function Update-Table {
        $r=$review.Data
        if(!$r){return}
        $key=@('After','During','DataFiles')[$review.Phase.SelectedIndex]
        $rows=@{}
        for($i=0;$i -lt 3;$i++){
            $col=@('Portable','Moved','Raw')[$i]
            foreach($p in $r.Runs[$i].$key){
                if(!$p -or $p.IndexOf($review.Filter.Text,[StringComparison]::OrdinalIgnoreCase) -lt 0){continue}
                if(!$rows.ContainsKey($p)){$rows[$p]=[pscustomobject]@{Path=$p;Portable='';Moved='';Raw=''}}
                $rows[$p].$col='  Yes'
            }
        }
        $review.Rows.ItemsSource=@($rows.Values | Sort-Object Path)
    }
    $review.Runs.Add_SelectionChanged({
        try{
            $dir=$files[$review.Runs.SelectedIndex].FullName
            $r=Get-Content -LiteralPath "$dir\report.json" -Raw | ConvertFrom-Json
            $review.Data=$r
            $review.Verdict.Text="$($r.App)   /   $($r.Verdict)"
            if(Test-Path -LiteralPath "$dir\attempts.json"){
                $steps=@(Get-Content -LiteralPath "$dir\attempts.json" -Raw|ConvertFrom-Json)
                $outcome=$steps[-1].Result
                if($steps[-1].Repair){$outcome+=". Retrying with $($steps[-1].Repair)"}
                $review.Verdict.Text="$($r.App)   /   Attempt $($steps.Count)   /   $outcome"
            }
            $review.Summary.Text="After exit      Portable  $($r.Runs[0].After.Count)        Moved  $($r.Runs[1].After.Count)        Raw  $($r.Runs[2].After.Count)"
            $review.Checks.Text="$($r.RetainedPaths.Count) Data paths persisted.  "+($r.Checks -join '    /    ')
            Update-Table
        }catch{$review.Verdict.Text='Could not read the report';$review.Rows.ItemsSource=$null}
    })
    $review.Phase.Add_SelectionChanged({Update-Table})
    $review.Filter.Add_TextChanged({Update-Table})
    $review.Files.Add_Click({Start-Process explorer.exe -WindowStyle Normal -ArgumentList ('"'+$files[$review.Runs.SelectedIndex].FullName+'"')})
    $review.Runs.SelectedIndex=$index
    if($SmokeTest){
        $review.Filter.Text='obsidian'
        if($review.Verdict.Text -notlike 'ObsidianPortable*' -or $review.Rows.Items.Count -eq 0){throw 'Report comparison failed'}
        $review.Summary.Text
        $review.Rows.Items.Count
        return
    }
    [void]$dialog.ShowDialog()
}
