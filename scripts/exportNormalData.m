function exportNormalData(modelName)
%EXPORTNORMALDATA  Phase 2 -- run the normal model and write the baseline CSVs.
%
%   exportNormalData()                % uses normal_model
%   exportNormalData('normal_model')
%
%   Writes, into data/normal:
%       normal_H3_PV.csv, normal_H2_PV.csv, normal_H3_load.csv,
%       normal_H2_load.csv, normal_inverter.csv, normal_grid.csv
%   all on the same 0:Ts_out:T_end time grid so they can be joined column
%   by column in Phase 4.
%
%   PREREQUISITE: build the model first with build_normal_model, which
%   names and marks for logging every signal listed in microgrid_signals.
%   If one is missing, this script names it and lists what was logged.

arguments
    modelName (1,:) char = 'normal_model'
end

proj = currentProject;
root = proj.RootFolder;
outDir = fullfile(root, 'data', 'normal');
S = microgrid_signals();

% Loading the model runs its PreLoadFcn, which loads the profiles and
% microgrid_params into the base workspace. Run the parameter script here
% too, so this function does not depend on what happens to be in base.
load_system(modelName);
microgrid_params;   % defines prm, the structure holding every model number

% The model already carries the right solver and output settings (set by
% build_normal_model step 15), so the run needs no overrides.
fprintf('Simulating %s over %g h ... this takes a minute.\n', modelName, prm.T_end/3600);
simOut = sim(Simulink.SimulationInput(modelName));

logs = simOut.sigsOut;
t    = (0:prm.Ts_out:prm.T_end)';

names = fieldnames(S.csv);
for k = 1:numel(names)
    fileStem = names{k};
    tags     = S.csv.(fileStem);
    T = table(t, 'VariableNames', {'time_s'});
    for j = 1:numel(tags)
        T.(tags{j}) = getSignal(logs, tags{j}, t);
    end
    outFile = fullfile(outDir, [fileStem '.csv']);
    writetable(T, outFile);
    fprintf('  wrote %s  (%d rows, %d columns)\n', ...
        [fileStem '.csv'], height(T), width(T));
end

fprintf('Done. %d CSV files in %s\n', numel(names), outDir);
end

% =====================================================================
function y = getSignal(logs, tagName, t)
%GETSIGNAL  Pull one logged signal by name and put it on the time grid t.
el = [];
try
    el = get(logs, tagName);      % Simulink.SimulationData.Dataset
catch
end
if isempty(el)
    error('exportNormalData:missingSignal', ...
        ['Signal "%s" is not in the logged data.\n' ...
         'In the model, click the line carrying that signal, give it that ' ...
         'exact name, then right-click it and choose "Log Selected Signals".\n' ...
         'Logged names present: %s'], ...
        tagName, strjoin(string(logs.getElementNames), ', '));
end
y = interp1(el.Values.Time, double(el.Values.Data), t, 'linear', 'extrap');
end
