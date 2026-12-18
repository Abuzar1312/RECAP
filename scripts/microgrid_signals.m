function S = microgrid_signals()
%MICROGRID_SIGNALS  Single source of truth for signal and CSV names.
%
%   S = microgrid_signals()
%
%   Every script reads its column names from here, so a rename happens in
%   one place instead of six. The tag names are the Goto tags created by
%   the Phase 1 builder inside normal_model.slx.
%
%   S.csv    : struct, CSV file name -> cell array of Simulink tag names
%   S.tags   : all tags, in one list
%   S.columns: the six signal columns, in the order the dataset uses

S.csv = struct( ...
    'normal_H3_PV',   {{'P_ac_H3'}}, ...
    'normal_H2_PV',   {{'P_ac_H2'}}, ...
    'normal_H3_load', {{'P_load_H3'}}, ...
    'normal_H2_load', {{'P_load_H2'}}, ...
    'normal_inverter',{{'P_dc_H3','P_ac_H3','P_dc_H2','P_ac_H2'}}, ...
    'normal_grid',    {{'P_net_H3','P_net_H2','P_net_H4','Power_Secondary', ...
                        'V_H1','V_H2','V_H3','V_H4'}} );
% V_H1 to V_H4 are the four group tap voltages in RMS volts: the model works in
% phasors whose magnitude is a peak value, and the build divides by sqrt(2)
% before logging, so 200 V nominal reads 200 and not 283. P_net_H4 is House 4's
% exchange with the transformer: batteries and no panels, so it imports all day
% and imports a little more between 12:00 and 18:00 while they charge. The home
% voltages inside the house blocks are on scopes only, not here: they differ by
% about a volt and would be one more column per home per second.

S.tags = unique([S.csv.normal_H3_PV, S.csv.normal_H2_PV, ...
                 S.csv.normal_H3_load, S.csv.normal_H2_load, ...
                 S.csv.normal_inverter, S.csv.normal_grid], 'stable');

% Column order used when the six signals are read side by side. Keep it
% fixed: anything reading the data depends on it.
% The four voltages and P_net_H4 are not in this list: they are exported for
% inspection, not as detector inputs.
S.columns = {'PV_H3','PV_H2','Load_H3','Load_H2','Inv_H3','Grid'};
S.columnTags = {'P_ac_H3','P_ac_H2','P_load_H3','P_load_H2','P_dc_H3','Power_Secondary'};

end
