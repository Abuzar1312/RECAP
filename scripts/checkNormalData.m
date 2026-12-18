function ok = checkNormalData()
%CHECKNORMALDATA  Phase 2 acceptance check, read from the exported CSVs.
%
%   ok = checkNormalData()
%
%   Reads data/normal/*.csv and prints the acceptance table. No simulation:
%   this checks the data you will actually train on, which is the thing that
%   matters. HOW_TO_RUN.md lists the commands.
%
%   Every row must pass before Phase 3. A step or a dip left in the
%   baseline teaches the Phase 4 detector that discontinuities are normal,
%   and it will then miss the real injections.

proj = currentProject;
d = fullfile(proj.RootFolder, 'data', 'normal');

% The output grid is set in microgrid_params, so every count below follows
% from it rather than from a number typed in here. Change Ts_out there and
% this check follows on its own.
prm = readParams();
expectRows = round(prm.T_end/prm.Ts_out) + 1;

pv3 = readtable(fullfile(d, 'normal_H3_PV.csv'));
pv2 = readtable(fullfile(d, 'normal_H2_PV.csv'));
ld3 = readtable(fullfile(d, 'normal_H3_load.csv'));
ld2 = readtable(fullfile(d, 'normal_H2_load.csv'));
inv = readtable(fullfile(d, 'normal_inverter.csv'));
grd = readtable(fullfile(d, 'normal_grid.csv'));

at = @(T, c, s) interp1(T.time_s, T.(c), s);
night = pv3.time_s < 4*3600 | pv3.time_s > 20*3600;

% House 2 and House 3 are the two houses with panels: every home of theirs has
% its own, listed home by home in microgrid_params. The midday total of a
% house is therefore the sum over its homes of what each panel gives through
% its own inverter, worked out here from prm so that changing a panel in the
% list changes this check with it. prm.face_Hx is the share of a south panel's
% sun an east or west one gets, and the min is the inverter clipping at its own
% rating. House 1 has no panel and House 4 none either, so neither appears.
expAc3 = sum(min(prm.Prat_H3, prm.Ppv_H3 * prm.soil_H3 .* prm.face_H3 * prm.eta_inv));
expAc2 = sum(min(prm.Prat_H2, prm.Ppv_H2 * prm.soil_H2 .* prm.face_H2 * prm.eta_inv));

rows   = height(pv3);
noon3  = at(pv3, 'P_ac_H3', 43200);
noon2  = at(pv2, 'P_ac_H2', 43200);
dark   = max(abs([pv3.P_ac_H3(night); pv2.P_ac_H2(night)]));
minPv  = min([pv3.P_ac_H3; pv2.P_ac_H2]);
% 12:00:00 is the instant each home battery's controller switches off, so the
% sample sits exactly on the edge. Read the export one minute later instead.
net3   = at(grd, 'P_net_H3', 43260);
% What House 3 takes from the street at 12:01 must be what its homes consume
% less what their panels make: House 3 is the panel-only house, so there is no
% battery in it to absorb the difference at any time of day. Both sides are
% measured, in two other files, so this also checks that the three exports
% agree and that the sign convention is the one the docs claim, import
% positive. It is not written as 'the house exports at noon': with a small
% panel on every home, a community chosen through makeCommunity can quite
% correctly import all day. The tolerance comes from the two measured sides
% rather than from their difference, which may be near zero.
load3n  = at(ld3, 'P_load_H3', 43260);
pv3n    = at(pv3, 'P_ac_H3',   43260);
expNet3 = load3n - pv3n;
tolNet3 = max(0.01*(abs(load3n) + abs(pv3n)), 50);
eff3   = at(inv, 'P_ac_H3', 43200) / at(inv, 'P_dc_H3', 43200);
% Start-up: at t = 0 the power measurement begins at zero and reaches the
% real load one sample later. That first step is the solver starting, not an
% event in the data, so the step test skips the first minute and reports the
% start-up value separately.
warm  = round(60/prm.Ts_out) + 1;            % skip the first minute, whatever the grid
dstep = abs(diff(ld3.P_load_H3(warm:end)));  % sample to sample, catches a short event
tstep = ld3.time_s(warm+1:end);
[jump, ji] = max(dstep);
% The yardstick has to mean the same thing at any Ts_out. Sample-to-sample
% differences shrink as the grid gets finer, so the scale is taken from the
% change across one minute instead, which is the resolution the load profile
% itself is defined at.
n60     = max(1, round(60/prm.Ts_out));
typical = median(abs(diff(ld3.P_load_H3(warm:n60:end))));
startup = abs(ld3.P_load_H3(2) - ld3.P_load_H3(1));

% The two events that had to be removed sat at 08:00 and 11:00. Check those
% moments directly rather than relying on the global maximum.
nearEvent = @(h) max(dstep(abs(tstep - h*3600) <= 300));
ev08 = nearEvent(8);
ev11 = nearEvent(11);

fprintf('\n  Phase 2 acceptance -- data/normal\n');
fprintf('  ---------------------------------\n');
% Say which community this data came from, so the table is not read against
% the wrong one. One house per type: prm.types.n counts the homes of each.
t = prm.types.n;
fprintf(['  Community: %d grid only, %d panel and battery, %d panel only, ' ...
         '%d battery only (%d homes in four houses)\n'], ...
    t(1), t(2), t(3), t(4), sum(t));
r = {};
r(end+1,:) = {'rows per file',            rows,  expectRows,  rows == expectRows};
% A relative tolerance cannot be used on its own: a house may have no panels
% at all, and then the expected value is 0 and a division by it would fail a
% correct model. Two per cent, or 1 W, whichever is larger.
r(end+1,:) = {'P_ac_H3 at 12:00 (W)',     noon3, expAc3,      abs(noon3-expAc3) < max(0.02*expAc3, 1)};
r(end+1,:) = {'P_ac_H2 at 12:00 (W)',     noon2, expAc2,      abs(noon2-expAc2) < max(0.02*expAc2, 1)};
r(end+1,:) = {'PV at night, max |P| (W)', dark,  0,           dark < 1e-6};
r(end+1,:) = {'min PV, never negative(W)',minPv, 0,           minPv >= -1e-6};
r(end+1,:) = {'inverter efficiency',      eff3,  0.95,        abs(eff3-0.95) < 0.01};
r(end+1,:) = {'P_net_H3 at 12:01 (W)',    net3,  expNet3,     abs(net3-expNet3) < tolNet3};
r(end+1,:) = {'typical step per min (W)', typical, 0,         true};
r(end+1,:) = {'biggest load step (W)',    jump,  0,           jump < max(10*typical, 50)};
r(end+1,:) = {'step at 08:00 (W)',        ev08,  0,           ev08 < max(10*typical, 50)};
r(end+1,:) = {'step at 11:00 (W)',        ev11,  0,           ev11 < max(10*typical, 50)};
stepRows = (size(r,1)-2):size(r,1);   % the three step tests, fixed before more rows are added
% The three group voltages, in RMS volts. The test is 10 % of nominal, the band
% EN 50160 sets for the supply voltage of a low-voltage network, and it is what
% says the transformer rating and the line sections are right for the number of
% homes. Holding every sample of the day to it is stricter than the standard
% itself, which asks for 95 % of the ten-minute averages over a week. 5 % is the
% tighter figure a planner would aim at; the printout below gives the worst
% deviation either way, and says so when the day goes outside 5 %. The first
% minute is skipped for the same reason as the load steps, the measurement
% having to settle.
% Which voltages to test is taken from the file itself, so a house added to
% the model is tested as soon as its column is exported and an older export
% is still read correctly.
vcols = grd.Properties.VariableNames(~cellfun('isempty', ...
    regexp(grd.Properties.VariableNames, '^V_H\d+$')));
hasV  = ~isempty(vcols);
if hasV
    vdev = 0; vlo = inf; vhi = -inf;
    for iv = 1:numel(vcols)
        v    = grd.(vcols{iv})(warm:end);
        vdev = max(vdev, max(abs(v - prm.V_nom)) / prm.V_nom);
        vlo  = min(vlo, min(v));
        vhi  = max(vhi, max(v));
    end
    r(end+1,:) = {'worst house voltage (%)', 100*vdev, 10, vdev < 0.10};
else
    vdev = NaN; vlo = NaN; vhi = NaN;
    r(end+1,:) = {'worst house voltage (%)', NaN,      0,  false};
end

for i = 1:size(r, 1)
    if r{i,4}
        mark = 'pass';
    else
        mark = 'FAIL';
    end
    fprintf('  %-26s %10.3f   %s\n', r{i,1}, r{i,2}, mark);
end

fprintf('\n  Biggest step is at %.2f h. Start-up step at t = 0 was %.0f W\n', ...
    tstep(ji)/3600, startup);
fprintf('  (the solver reaching the real load on the second sample, expected).\n');
if hasV
    fprintf('  The %d house voltages ran between %.1f and %.1f V RMS (nominal %g V),\n', ...
        numel(vcols), vlo, vhi, prm.V_nom);
    fprintf('  worst deviation %.1f %%.\n', 100*vdev);
    if vdev > 0.05
        fprintf('  That is inside the 10 %% EN 50160 allows a low-voltage supply, but\n');
        fprintf('  outside the 5 %% a planner would aim at. It happens at the evening\n');
        fprintf('  peak, when every home is drawing from the transformer and the\n');
        fprintf('  batteries that had charge have run down.\n');
    end
else
    fprintf('  No V_Hx column: this data was exported before the house\n');
    fprintf('  voltages were logged. Rebuild the model and export again.\n');
end
if ~all([r{stepRows,4}])
    fprintf('  A step that size is an event surviving the build -- the baseline\n');
    fprintf('  is not clean and the attacks must not be built on it.\n');
end

% loads must differ between the houses, or the IDS has duplicate columns. Each
% house draws prm.n_Hx * prm.k_Hx house-loads of the one profile, so two houses
% coincide exactly when those products are equal, which a choice of counts can
% do: it is the counts to change, not the model.
sameLoad = max(abs(ld3.P_load_H3 - ld2.P_load_H2)) < 1;
fprintf('  %-26s %10s   %s\n', 'houses have distinct loads', '', ternary(~sameLoad, 'pass', 'FAIL'));
if sameLoad
    fprintf(['  House 2 and House 3 draw the same load: %g homes x %g and %g x %g\n'], ...
        prm.n_H2, prm.k_H2, prm.n_H3, prm.k_H3);
    fprintf(['  are the same number of house-loads. Change one of the two counts\n'...
             '  with makeCommunity, so the detector does not get a duplicate column.\n']);
end

ok = all([r{:,4}]) && ~sameLoad;
if ok
    fprintf('\n  Baseline is clean. Ready for Phase 3.\n\n');
else
    fprintf('\n  Something is off above -- do not build the attacks on this data.\n\n');
end
if nargout == 0
    clear ok    % called as a command, so do not leave an 'ans' behind
end
end

function s = ternary(c, a, b)
if c, s = a; else, s = b; end
end

function p = readParams()
%READPARAMS  Run the parameter script in its own workspace and hand back
%the structure it defines.
microgrid_params;
p = prm;
end
