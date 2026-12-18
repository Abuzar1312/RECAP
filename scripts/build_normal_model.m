function build_normal_model(varargin)
%BUILD_NORMAL_MODEL  Build normal_model.slx from the RECAP paper model EC.slx.
%
%   build_normal_model
%   build_normal_model('Source','models/EC.slx', 'Target','models/normal_model.slx')
%   build_normal_model('SmokeTest',false)      % skip the two 5-minute check simulations
%   build_normal_model('FullCheck',true)       % also run the full 24 h and print the acceptance table
%   build_normal_model('Verbose',true)         % list every build step as it runs
%
%   By default the build is quiet: it prints the check results and the finished
%   file, nothing else. 'Verbose',true lists all the steps. Either way, if a
%   step fails the message names the step it stopped on.
%
%   What it builds, starting from EC.slx (the model of the RECAP paper):
%     * The community solar panel and the community battery are removed.
%     * Four house blocks, one per type of home (makeCommunity asks in a pop-up how many
%       homes of each type the community has, and microgrid_params.m reads the answer):
%         House 1  Type 1  grid only
%         House 2  Type 2  grid + solar panel + battery   (PV_H2 above it, Battery_H2 beside it)
%         House 3  Type 3  grid + solar panel, no battery (PV_H3 above it)
%         House 4  Type 4  grid + battery, no solar panel (Battery_H4 beside it)
%       PV_Hx holds one panel and inverter per home; BMS_H2, BMS_H3 and BMS_H4 work home
%       by home: BMS_H2 and BMS_H4 run the paper's battery controller law and SOC equation
%       once per home, BMS_H3 only counts each home's energy (it has no battery to run).
%       A battery with no panel (House 4) also charges at prm.I_charge while the paper's
%       controller is off, 12:00 to 18:00, when the street has solar power to spare.
%     * Each house block is a group of homes (10, 20, 15 and 5 unless the pop-up says
%       otherwise): double-click House 1 and you see Home 1 .. Home 10, each a copy of
%       the paper's load with its own service cable and its own voltmeter, and (in
%       House 2, 3 and 4) a display of its own panel, battery and solar share. Every
%       home's type is written under its block, and every house's type under the house.
%     * Every house hangs on its own line section (the paper's four series RL feeders, with
%       cable values for 50 homes) with a voltage meter V_Hx and a current meter I_Hx at
%       the tap, as in the paper figure; the transformer is rated for the street.
%     * One clean row: meters, panel, house, battery; tags above and below; every wire
%       vertical or horizontal, none crossing. The homes live inside the house blocks.
%     * Scopes: per-house power rows, seven scopes (the seventh shows the four group
%       voltages), and 48 logged signals on a 1 s grid (prm.Ts_out; the Phase 2 export reads 27 of them).
%     * Saves the result and (by default) runs two short simulations: one around noon
%       (the paper's controller off, PV at its peak) and one at 10:00 (batteries on) to
%       prove the numbers and the battery balance.
%
%   Requirements: MATLAB R2024b or newer, Simulink, Simscape, Simscape Electrical.
%   microgrid_params.m and SmallScaleMicroGridSolarLoadData24h.mat must be on the path
%   (the script adds the source model's folder and the usual project folders for you).
%   microgrid_params.m puts every number of the model into one structure, prm, so the
%   base workspace holds the four profile arrays from the .mat plus prm; the blocks read
%   prm.G_peak, prm.k_H2, prm.AH_H3 and so on.
%
%   The script is idempotent: it always starts again from the untouched EC.slx and
%   overwrites normal_model.slx. If a step fails it stops and the message names the step.

% ------------------------------------------------------------------ options
p = inputParser;
p.addParameter('Source',   '', @(s) ischar(s) || isstring(s));
p.addParameter('Target',   '', @(s) ischar(s) || isstring(s));
p.addParameter('SmokeTest', true,  @islogical);
p.addParameter('FullCheck', false, @islogical);
p.addParameter('Verbose',   false, @islogical);   % false: no per-step printout
p.parse(varargin{:});
opt = p.Results;

src = locateSource(char(opt.Source));
srcDir = fileparts(src);
[~, srcName] = fileparts(src);
if isempty(opt.Target)
    target = fullfile(srcDir, 'normal_model.slx');
else
    target = char(opt.Target);
    if isempty(fileparts(target)), target = fullfile(pwd, target); end
end
[~, mdl] = fileparts(target);          % 'normal_model'
wsys = mdl;                            % the system wire() draws in (a house or a home while they are built)

% The package keeps microgrid_params.m in scripts/ and the .mat in data/raw/ (or both
% next to the model). Probe the usual folders and add whichever holds the files, so the
% checks below and the model's own PreLoadFcn (which loads the .mat by name) work.
matFile = 'SmallScaleMicroGridSolarLoadData24h.mat';
addpath(srcDir);
here = fileparts(mfilename('fullpath'));
root = fileparts(srcDir); if isempty(root), root = pwd; end
cands = {srcDir, here, pwd, fullfile(root, 'scripts'), fullfile(root, 'data', 'raw'), fullfile(root, 'data'), root};
for ci = 1:numel(cands)
    c = cands{ci};
    if isfolder(c) && (isfile(fullfile(c, 'microgrid_params.m')) || isfile(fullfile(c, matFile)))
        addpath(c);
    end
end
if exist('microgrid_params', 'file') ~= 2
    error('build_normal_model:params', ...
        'microgrid_params.m not found: not on the path, not in scripts/, not next to %s, not next to this script.', src);
end
if exist(matFile, 'file') ~= 2
    error('build_normal_model:mat', ...
        ['%s not found: not on the path, not in data/raw/, not next to the model. The model''s PreLoadFcn ' ...
         'loads it by name, so its folder must be on the path (also later, when you open normal_model.slx).'], matFile);
end
evalin('base', sprintf('load(''%s'')', matFile));
prm = readParams();                      % validated first, in its own workspace ...
evalin('base', 'microgrid_params;');     % ... then the same structure goes to the base workspace for the blocks

load_system('simulink');
PQ_PATTERN = '^Active & Reactive Power\s+\(Phasor Type\)$';   % the block name contains a newline
if opt.Verbose
    fprintf('build_normal_model: %s  ->  %s\n', src, target);
else
    fprintf('Building normal_model.slx from EC.slx, about a minute.\n');
end

% ------------------------------------------------------------------ layout (root, pixels)
% Four groups on one row, one per type of home: House 1 alone (grid only), House 2 with a
% panel above-left and a battery to the right, House 3 with a panel only, House 4 with a
% battery only. A group with a panel keeps its house 150 px in; one without, 70 px in.
Y_RAIL_BOTTOM = 481;                     % the return conductor, one straight line
G = struct('g', {930, 1290, 1900, 2350}, 'withPv', {false, true, true, false}, 'withBatt', {false, true, false, true});
NG = numel(G);                           % four house groups
FEEDER_X = [800 1160 1770 2220];         % left edge of Feeder_1..4 on the top rail (y = 90)
impSign = -1;                            % set in stepMeters: the sign that turns I_Hx into the controller's convention
nWired = struct('points', 0, 'point_form', 0, 'router', 0);   % how wire() drew each root line (stepSave reports)
nWiredIn = struct('points', 0, 'point_form', 0, 'router', 0); % the same for the wires inside the house blocks and homes
routerList = {};                       % which wires the router drew (stepSave names them, so a note says where to look)
% ------------------------------------------------------------------ layout (inside a house block, pixels)
% The homes of a group, five to a row, each a small version of the original model's device blocks
% (down-facing: the command input and the live terminal on top, the return terminal below).
% A From [I_cmd] tag sits above each home; the live rail runs 70 px above a row, the return
% rail 40 px below it; the live trunk comes down the left side from the group's current
% meter (whose terminals end about 130 px down, so the first rail at y0 - 70 = 160 is below
% them), the return trunk goes up the right side to Conn2.
HG = struct('x0', 260, 'y0', 230, 'w', 120, 'h', 80, 'px', 180, 'py', 210, 'perRow', 5);
looseFlagUnreliable = false;     % set once a line known to be joined at both ends reads as 'not connected'

% ------------------------------------------------------------------ steps
runStep( 1, 'Open EC.slx and save it as normal_model.slx',             @stepSaveAs);
runStep( 2, 'Append microgrid_params to the PreLoadFcn',              @stepPreLoad);
runStep( 3, 'Per-home controllers in BMS_H2, BMS_H3 and BMS_H4',     @stepBms);
runStep( 4, 'Clear the old community wiring and blocks',              @stepClearCommunity);
runStep( 5, 'Scenario: weather, one load current per house group',    @stepScenario);
runStep( 6, 'Transformer rating and the four line sections',          @stepFeeders);
runStep( 7, 'Devices: House 2, House 4, PV_H3, Battery_H4',          @stepDevices);
runStep( 8, 'Homes inside House 1, 2, 3 and 4',                       @stepHomes);
runStep( 9, 'One panel and inverter per home in PV_H2 and PV_H3',     @stepPvChains);
runStep(10, 'Voltage and current meter at every house tap',           @stepMeters);
runStep(11, 'Rails, taps and house nodes',                            @stepRails);
runStep(12, 'Signal tags above and below the devices',                @stepDeviceTags);
runStep(13, 'Scopes: combine the per-house currents and states',      @stepScopesCombine);
runStep(14, 'Scopes: per-house power rows',                           @stepScopesPower);
runStep(15, 'Scopes: seven scopes, group voltages, logged lines',     @stepScopesSeven);
runStep(16, 'Solver and logging settings',                            @stepConfig);
runStep(17, 'Tidy the root and save',                                 @stepSave);
if opt.SmokeTest
    runStep(18, 'Smoke test: 5 minutes at noon and 5 minutes at 10:00', @stepSmokeTest);
end
if opt.FullCheck
    runStep(19, 'Full 24 h run and acceptance table',                 @stepFullCheck);
end
fprintf('\nnormal_model.slx is ready: %s\n', target);
fprintf('Open it with  open_system(''%s'')\n', mdl);

% ================================================================== step bodies
    function stepSaveAs()
        if bdIsLoaded(mdl),     close_system(mdl, 0);     end
        if bdIsLoaded(srcName), close_system(srcName, 0); end
        if exist(target, 'file') == 4 || exist(target, 'file') == 2
            delete(target);
        end
        load_system(src);
        save_system(srcName, target);          % renames the loaded model to normal_model
        assert(bdIsLoaded(mdl), 'model %s did not load after save_system', mdl);
        % sanity: the blocks the rest of the script relies on (names as in EC.slx)
        for b = {'PV', 'Battery', 'House 1', 'House 3', 'Scenario', 'Scopes', 'Battery_Control', ...
                 'Subsystem', 'Linear Transformer', 'Voltage Measurement', 'meas cur1', ...
                 'Ground1', 'meas cur4', 'Voltage Measurement1', ...
                 'Series RLC Branch', 'Series RLC Branch1', 'Series RLC Branch2', 'Series RLC Branch3', ...
                 'Voltage Measurement2', 'Voltage Measurement3', 'Voltage Measurement4', ...
                 'meas cur2', 'meas cur3', 'meas cur5', 'Magnitude-Angle to Complex', 'Gain3', ...
                 'From13', 'Goto6', 'Gain4', 'Goto14', 'Scenario/Break Alg Loop2', 'Scenario/Gain2', ...
                 'Scenario/Goto1', 'Scenario/Load1_I', 'Scenario/Load2_I', 'Scenario/Load3_I', ...
                 'Scenario/Vsec', 'Scenario/Product1', 'Scenario/Gain3', 'Scenario/Break Alg Loop1', ...
                 'PV/Controlled Current Source', ...
                 'House 1/In1', 'House 1/Out1', 'House 1/Conn1', 'House 1/Conn2', ...
                 'House 3/In1', 'House 3/Out1', 'House 3/Conn1', 'House 3/Conn2', ...
                 'Scopes/Selector', 'Scopes/Selector1'}
            mustExist([mdl '/' b{1}]);
        end
        blockByPattern(mdl, '^Complex to\s+Magnitude-Angle1$');
        blockByPattern(mdl, '^Partial\s+Shading$');
        blockByPattern([mdl '/Scopes'], PQ_PATTERN);   % 'Active & Reactive Power\n(Phasor Type)'
        blockByPattern([mdl '/Scenario'], '^Math\s+Function1$');            % 'Math\nFunction1', the load chain's conj
        blockByPattern([mdl '/Scenario'], '^Load Data\s+1-D Lookup Table$'); % 'Load Data\n1-D Lookup Table'
        for hs = {'House 1', 'House 3'}     % the load the homes are copied from
            blockByPattern([mdl '/' hs{1}], '^Controlled Current Source\d*$');
            blockByPattern([mdl '/' hs{1}], '^Snubber\d*$');
            blockByPattern([mdl '/' hs{1}], '^meas cur\d*$');
        end
        assert(any(strcmp(get_param([mdl '/Subsystem'], 'MaskNames'), 'AH')), ...
            'the SOC block "Subsystem" has no mask parameter AH (is this the EC.slx from the RECAP paper?)');
    end

    function stepPreLoad()
        % The model needs the load profiles (.mat) and microgrid_params in the base workspace
        % whenever it is opened, not only during this build. The callback loads the .mat by
        % name if its folder is on the path, else from data/raw of the open project, else from
        % data/raw beside the models folder, and only then warns (keeping whatever
        % startupProject has already put in the workspace).
        cb = strjoin({ ...
            ['recap_mat = ''' matFile ''';'], ...
            'recap_prj = matlab.project.rootProject;', ...
            'if exist(recap_mat, ''file'') ~= 2 && ~isempty(recap_prj)', ...
            '    recap_mat = fullfile(recap_prj.RootFolder, ''data'', ''raw'', recap_mat);', ...
            'end', ...
            'if exist(recap_mat, ''file'') ~= 2', ...
            ['    recap_mat = fullfile(fileparts(which(''' mdl '.slx'')), ''..'', ''data'', ''raw'', ''' matFile ''');'], ...
            'end', ...
            'if exist(recap_mat, ''file'') == 2', ...
            '    load(recap_mat);', ...
            'elseif ~exist(''HPD_1min'', ''var'')', ...
            ['    warning(''' mdl ':mat'', ''' matFile ' not found: open the RECAP project (or put data/raw on the path), then reopen the model'');'], ...
            'end', ...
            'clear recap_mat recap_prj', ...
            'microgrid_params;'}, newline);
        set_param(mdl, 'PreLoadFcn', cb);
        evalin('base', cb);      % run it once now: a mistake would show here, not when the model is next opened
    end

    function stepBms()
        % One management block per house group that has a panel or a battery (House 2, 3 and 4).
        % Every home has its own panel and its own battery (or none), so the block works on vectors
        % with one entry per home (prm.n_Hx entries, Home 1 first) and runs the paper's controller
        % law for each home separately:
        %   power the home sends to the grid  P_exp = P_pv + P_batt - P_load   (per home, W)
        %   Battery_Control (the paper's): off -> hold; on -> integrate Ki_batt*(0 - P_exp) into a
        %   current, clamped, reset when the controller switches off at 12:00
        %   SOC guard: a battery stops discharging at prm.SOC_min and stops charging at prm.SOC_max;
        %   a home with no battery has a limit of 0 A
        %   midday charge: a battery with no panel of its own (House 4) charges at prm.I_charge while
        %   the paper's controller is off (12:00 to 18:00); prm.Ichg_Hx is 0 for every other home
        %   SOC model (the paper's equation, per home): SOC = SOC0 - 100*integral(I)/(3600*AH)
        % The group's battery current is the sum over the homes, at the angle of Vsec as in the
        % paper, and drives the group's battery block at the root; House 3 has no battery block, so
        % BMS_H3 has no such output and only counts each home's panel, load and energy. House 4 has
        % no panel block: its homes' panel power is a vector of zeros. Every vector
        % comes from a Constant block (1-D, one entry per home) multiplied by a scalar, so the
        % signal sizes follow prm.n_Hx by themselves.
        angleBlk = blockByPattern(mdl, '^Complex to\s+Magnitude-Angle1$');
        for sfx = {'H2', 'H3', 'H4'}
            sx = sfx{1}; s = [mdl '/BMS_' sx]; N = prm.(['n_' sx]);
            Lb = geom(str2double(sx(2)));           % which devices this group has at the root
            assert(numel(prm.(['AH_' sx])) == N, 'prm.AH_%s needs one entry per home', sx);
            add_block('built-in/Subsystem', s, 'Position', [0 0 100 60]);   % moved in stepSave
            C = @(nm, val, pos) add_block('simulink/Sources/Constant', [s '/' nm], 'Value', val, 'VectorParams1D', 'on', 'Position', pos);
            P2 = @(nm, ops, pos) add_block('simulink/Math Operations/Product', [s '/' nm], 'Inputs', ops, 'Position', pos);
            % --- inputs: the standard house profile, the homes' panels, the group voltage, Vsec, the schedule
            add_block('simulink/Signal Routing/From', [s '/From_P_home'],  'GotoTag', 'P_home',            'ShowName', 'off', 'Position', [30 33 110 57]);
            if Lb.withPv
                pvBlk = 'From_P_pv';
                add_block('simulink/Signal Routing/From', [s '/From_P_pv'], 'GotoTag', ['P_ac_' sx '_homes'], 'ShowName', 'off', 'Position', [30 113 130 137]);
            else
                pvBlk = 'No_panels';                % a house with no panel block: 0 W for every home
                C(pvBlk, sprintf('zeros(1,prm.n_%s)', sx), [30 115 130 135]);
            end
            add_block('simulink/Signal Routing/From', [s '/From_V'],       'GotoTag', ['V_' sx],             'ShowName', 'off', 'Position', [30 193 110 217]);
            add_block('simulink/Signal Routing/From', [s '/From_Control'], 'GotoTag', 'Control',             'ShowName', 'off', 'Position', [30 273 110 297]);
            C('Load_share', sprintf('prm.n_%s*prm.k_%s*prm.w_%s', sx, sx, sx), [30 70 110 90]);
            P2('P_load_homes', '**', [160 30 190 95]);
            add_block('simulink/Math Operations/Complex to Magnitude-Angle', [s '/V_mag'], 'Output', 'Magnitude', 'Position', [150 190 190 220]);
            add_block('simulink/Math Operations/Gain', [s '/V_RMS'], 'Gain', '1/sqrt(2)', 'Position', [220 190 270 220]);
            % --- the power each home sends to the grid (export positive, the paper's convention)
            P2('P_batt_homes', '**', [560 190 590 250]);
            add_block('simulink/Math Operations/Sum', [s '/P_exp_homes'], 'Inputs', '++-', 'IconShape', 'rectangular', 'Position', [330 100 360 160]);
            % --- Battery_Control: the paper's controller, one per home
            bc = [s '/Battery_Control'];
            add_block('built-in/Subsystem', bc, 'Position', [420 255 520 335]);
            add_block('simulink/Sources/In1', [bc '/P_export'], 'Position', [20 43 50 57]);
            add_block('simulink/Sources/In1', [bc '/On'],       'Position', [20 133 50 147]);
            add_block('simulink/Sources/Constant', [bc '/Pref'], 'Value', sprintf('zeros(1,prm.n_%s)', sx), 'VectorParams1D', 'on', 'Position', [20 83 50 107]);   % the paper's Pref = 0, one per home
            add_block('simulink/Sources/Constant', [bc '/Ones'], 'Value', sprintf('ones(1,prm.n_%s)', sx), 'VectorParams1D', 'on', 'Position', [20 173 50 197]);
            add_block('simulink/Math Operations/Product', [bc '/On_each_home'], 'Inputs', '**', 'Position', [90 125 120 185]);   % the schedule, once per home (the reset)
            add_block('simulink/Signal Routing/Switch', [bc '/Switch'], 'Threshold', '0.5', 'Position', [190 70 220 130]);
            add_block('simulink/Math Operations/Sum', [bc '/Add6'], 'Inputs', '+-', 'Position', [260 60 280 120]);
            add_block('simulink/Math Operations/Gain', [bc '/Integral Gain'], 'Gain', 'prm.Ki_batt', 'Position', [310 75 360 105]);
            add_block('simulink/Continuous/Integrator', [bc '/Integrator'], 'ExternalReset', 'falling', 'LimitOutput', 'on', ...
                'UpperSaturationLimit', sprintf('max(prm.Imax_%s)+1', sx), 'LowerSaturationLimit', sprintf('-max(prm.Imax_%s)-1', sx), ...
                'InitialCondition', '0', 'Position', [400 70 440 130]);
            add_block('simulink/Sinks/Out1', [bc '/I_RMS'], 'Position', [490 93 520 107]);
            add_line(bc, 'Pref/1', 'Switch/1', 'autorouting', 'on');
            add_line(bc, 'On/1', 'Switch/2', 'autorouting', 'on');
            add_line(bc, 'P_export/1', 'Switch/3', 'autorouting', 'on');
            add_line(bc, 'Switch/1', 'Add6/1', 'autorouting', 'on');
            add_line(bc, 'P_export/1', 'Add6/2', 'autorouting', 'on');
            add_line(bc, 'Add6/1', 'Integral Gain/1', 'autorouting', 'on');
            add_line(bc, 'Integral Gain/1', 'Integrator/1', 'autorouting', 'on');
            add_line(bc, 'On/1', 'On_each_home/1', 'autorouting', 'on');
            add_line(bc, 'Ones/1', 'On_each_home/2', 'autorouting', 'on');
            add_line(bc, 'On_each_home/1', 'Integrator/2', 'autorouting', 'on');
            add_line(bc, 'Integrator/1', 'I_RMS/1', 'autorouting', 'on');
            % --- midday charge for a battery with no panel: -prm.Ichg_Hx while the controller is off
            add_block('simulink/Math Operations/Gain', [s '/Off_sign'], 'Gain', '-1', 'Position', [240 520 270 550]);
            add_block('simulink/Math Operations/Bias', [s '/Off'], 'Bias', '1', 'Position', [300 520 330 550]);     % 1 - On
            C('Charge_A', sprintf('-prm.Ichg_%s', sx), [240 580 320 600]);
            P2('Midday_charge', '**', [370 525 400 595]);
            add_block('simulink/Math Operations/Sum', [s '/I_command'], 'Inputs', '++', 'IconShape', 'rectangular', 'Position', [600 500 630 560]);
            % --- the SOC guard and each battery's own current limit
            C('I_limit', sprintf('prm.Imax_%s', sx), [560 280 640 300]);
            add_block('simulink/Logic and Bit Operations/Compare To Constant', [s '/Not_empty'], 'relop', '>', 'const', 'prm.SOC_min', 'Position', [560 330 610 360]);
            add_block('simulink/Logic and Bit Operations/Compare To Constant', [s '/Not_full'],  'relop', '<', 'const', 'prm.SOC_max', 'Position', [560 390 610 420]);
            add_block('simulink/Signal Attributes/Data Type Conversion', [s '/Not_empty_01'], 'OutDataTypeStr', 'double', 'Position', [630 330 680 360]);
            add_block('simulink/Signal Attributes/Data Type Conversion', [s '/Not_full_01'],  'OutDataTypeStr', 'double', 'Position', [630 390 680 420]);
            P2('Discharge_limit', '**', [710 280 740 350]);
            P2('Charge_limit_abs', '**', [710 380 740 440]);
            add_block('simulink/Math Operations/Gain', [s '/Charge_limit'], 'Gain', '-1', 'Position', [770 395 800 425]);
            add_block('simulink/Discontinuities/Saturation Dynamic', [s '/SOC_guard'], 'Position', [840 270 880 430]);
            % --- the SOC model, per home (the paper's equation; a home with no battery stays at SOC0 and shows 0)
            C('Per_Ah', sprintf('100./(3600*prm.AHs_%s)', sx), [900 460 980 480]);
            P2('Percent_per_s', '**', [1010 440 1040 500]);
            add_block('simulink/Math Operations/Gain', [s '/Discharge'], 'Gain', '-1', 'Position', [1070 455 1100 485]);
            add_block('simulink/Continuous/Integrator', [s '/SOC_model'], 'InitialCondition', 'prm.SOC0', 'Position', [1130 450 1170 490]);
            C('Has_battery', sprintf('double(prm.AH_%s > 0)', sx), [1130 520 1210 540]);
            P2('SOC_shown', '**', [1240 470 1270 530]);
            if Lb.withBatt
                % --- the group's state of charge (each battery weighed by its size)
                C('Ah_weight', sprintf('prm.AH_%s/max(sum(prm.AH_%s),1)', sx, sx), [1130 580 1210 600]);
                P2('SOC_weighted', '**', [1240 560 1270 620]);
                add_block('simulink/Math Operations/Sum', [s '/SOC_group'], 'Inputs', '+', 'IconShape', 'rectangular', 'Position', [1300 575 1330 605]);
                add_block('simulink/Signal Routing/Goto', [s '/Goto_SOC'], 'GotoTag', ['SOC_' sx], 'TagVisibility', 'global', 'ShowName', 'off', 'Position', [1380 580 1480 600]);
                % --- the group current for the root battery block: sum over homes, at the angle of Vsec, peak value
                add_block('simulink/Signal Routing/From', [s '/From_Vsec'], 'GotoTag', 'Vsec', 'ShowName', 'off', 'Position', [30 473 110 497]);
                add_block('simulink/Math Operations/Sum', [s '/I_group'], 'Inputs', '+', 'IconShape', 'rectangular', 'Position', [940 170 970 200]);
                add_block(angleBlk, [s '/Angle_of_Vsec'], 'Position', [150 470 180 500]);
                add_block([mdl '/Magnitude-Angle to Complex'], [s '/Current_phasor'], 'Position', [1010 160 1040 210]);
                add_block([mdl '/Gain3'], [s '/Peak_value'], 'Position', [1080 164 1145 208]);
                add_block('simulink/Signal Routing/Goto', [s '/Goto_Battery_I'], 'GotoTag', ['Battery_I_' sx], 'TagVisibility', 'global', 'ShowName', 'off', 'Position', [1190 174 1290 198]);
                add_block('simulink/Math Operations/Gain', [s '/Per_hour'], 'Gain', '1/3600', 'Position', [1010 230 1050 260]);
                add_block('simulink/Continuous/Integrator', [s '/Ah_model'], 'InitialCondition', '0', 'Position', [1080 225 1120 265]);
                add_block('simulink/Signal Routing/Goto', [s '/Goto_Ah'], 'GotoTag', ['Ah_' sx], 'TagVisibility', 'global', 'ShowName', 'off', 'Position', [1190 233 1290 257]);
            end
            % --- each home's mix: the share of its energy that did not come from the grid, so far today (%)
            add_block('simulink/Math Operations/Gain', [s '/Import_sign'], 'Gain', '-1', 'Position', [420 110 450 140]);   % import positive
            add_block('simulink/Discontinuities/Saturation', [s '/Import_only'], 'UpperLimit', 'inf', 'LowerLimit', '0', 'ZeroCross', 'off', 'Position', [480 110 510 140]);   % no zero-crossing search: a balanced home sits exactly at 0 W, and this only feeds the energy count
            add_block('simulink/Continuous/Integrator', [s '/E_import'], 'InitialCondition', '0', 'Position', [540 110 580 140]);
            add_block('simulink/Continuous/Integrator', [s '/E_load'],   'InitialCondition', '0', 'Position', [540 40 580 70]);
            add_block('simulink/Math Operations/Bias', [s '/Plus_1J'], 'Bias', '1', 'Position', [610 40 640 70]);   % no 0/0 at midnight
            P2('Grid_fraction', '*/', [670 50 700 130]);
            add_block('simulink/Math Operations/Gain', [s '/Grid_percent'], 'Gain', '-100', 'Position', [730 75 770 105]);
            add_block('simulink/Math Operations/Bias', [s '/Solar_share'], 'Bias', '100', 'Position', [800 75 830 105]);
            % --- what each home shows on its own display, and a scope of the homes
            add_block('simulink/Signal Routing/Mux', [s '/Mux_home_data'], 'Inputs', '4', 'Position', [1400 40 1405 160]);
            add_block('simulink/Signal Routing/Goto', [s '/Goto_Home_data'], 'GotoTag', ['Home_data_' sx], 'TagVisibility', 'global', 'ShowName', 'off', 'Position', [1440 88 1540 112]);
            add_block('simulink/Sinks/Scope', [s '/Scope_homes'], 'NumInputPorts', '4', 'Position', [1440 260 1480 340]);
            % --- wiring (signal lines only)
            L2 = @(a, b) add_line(s, a, b, 'autorouting', 'on');
            L2('From_P_home/1', 'P_load_homes/1');  L2('Load_share/1', 'P_load_homes/2');
            L2('From_V/1', 'V_mag/1');             L2('V_mag/1', 'V_RMS/1');
            h = L2([pvBlk '/1'], 'P_exp_homes/1');           nameAndLog(h, ['P_pv_' sx '_homes']);
            h = L2('P_batt_homes/1', 'P_exp_homes/2');       nameAndLog(h, ['P_batt_' sx '_homes']);
            h = L2('P_load_homes/1', 'P_exp_homes/3');       nameAndLog(h, ['P_load_' sx '_homes']);
            L2('V_RMS/1', 'P_batt_homes/1');
            L2('P_exp_homes/1', 'Battery_Control/1');        L2('From_Control/1', 'Battery_Control/2');
            L2('I_limit/1', 'Discharge_limit/1');            L2('Not_empty_01/1', 'Discharge_limit/2');
            L2('I_limit/1', 'Charge_limit_abs/1');           L2('Not_full_01/1', 'Charge_limit_abs/2');
            L2('Not_empty/1', 'Not_empty_01/1');             L2('Not_full/1', 'Not_full_01/1');
            L2('Charge_limit_abs/1', 'Charge_limit/1');
            L2('From_Control/1', 'Off_sign/1');              L2('Off_sign/1', 'Off/1');
            L2('Off/1', 'Midday_charge/1');                  L2('Charge_A/1', 'Midday_charge/2');
            L2('Battery_Control/1', 'I_command/1');          L2('Midday_charge/1', 'I_command/2');
            L2('Discharge_limit/1', 'SOC_guard/1');          L2('I_command/1', 'SOC_guard/2');         L2('Charge_limit/1', 'SOC_guard/3');
            h = L2('SOC_guard/1', 'P_batt_homes/2');         set_param(h, 'Name', ['I_batt_' sx '_homes']);
            L2('SOC_guard/1', 'Percent_per_s/1');            L2('Per_Ah/1', 'Percent_per_s/2');
            L2('Percent_per_s/1', 'Discharge/1');            L2('Discharge/1', 'SOC_model/1');
            L2('SOC_model/1', 'Not_empty/1');                L2('SOC_model/1', 'Not_full/1');
            L2('SOC_model/1', 'SOC_shown/1');                L2('Has_battery/1', 'SOC_shown/2');
            if Lb.withBatt
                L2('SOC_model/1', 'SOC_weighted/1');         L2('Ah_weight/1', 'SOC_weighted/2');
                L2('SOC_weighted/1', 'SOC_group/1');         L2('SOC_group/1', 'Goto_SOC/1');
                L2('SOC_guard/1', 'I_group/1');              L2('I_group/1', 'Current_phasor/1');
                L2('From_Vsec/1', 'Angle_of_Vsec/1');        L2('Angle_of_Vsec/1', 'Current_phasor/2');
                L2('Current_phasor/1', 'Peak_value/1');      L2('Peak_value/1', 'Goto_Battery_I/1');
                L2('I_group/1', 'Per_hour/1');               L2('Per_hour/1', 'Ah_model/1');   L2('Ah_model/1', 'Goto_Ah/1');
            end
            L2('P_exp_homes/1', 'Import_sign/1');
            h = L2('Import_sign/1', 'Import_only/1');        nameAndLog(h, ['P_net_' sx '_homes']);
            L2('Import_only/1', 'E_import/1');               L2('P_load_homes/1', 'E_load/1');
            L2('E_load/1', 'Plus_1J/1');
            L2('E_import/1', 'Grid_fraction/1');             L2('Plus_1J/1', 'Grid_fraction/2');
            L2('Grid_fraction/1', 'Grid_percent/1');         L2('Grid_percent/1', 'Solar_share/1');
            L2([pvBlk '/1'], 'Mux_home_data/1');             L2('P_batt_homes/1', 'Mux_home_data/2');
            h = L2('SOC_shown/1', 'Mux_home_data/3');        nameAndLog(h, ['SOC_' sx '_homes']);
            h = L2('Solar_share/1', 'Mux_home_data/4');      nameAndLog(h, ['Solar_share_' sx '_homes']);
            L2('Mux_home_data/1', 'Goto_Home_data/1');
            L2('Import_sign/1', 'Scope_homes/1');            L2('P_batt_homes/1', 'Scope_homes/2');
            L2('SOC_shown/1', 'Scope_homes/3');              L2('Solar_share/1', 'Scope_homes/4');
            try   % cosmetic, never fatal
                cfg = get_param([s '/Scope_homes'], 'ScopeConfiguration');
                cfg.Title = sprintf('House %s homes: grid import (W), battery (W, + out), battery %%, solar share %%', sx(2));
            catch
            end
            assertNoDangling(s); assertNoDangling(bc);
        end
    end

    function stepClearCommunity()
        % --- templates copied from the original model's own tags first, so the new tags look the same
        %     (smaller font than the original 14/16 pt: the new tags carry longer names in boxes of the same size)
        add_block([mdl '/From13'], [mdl '/_tpl_From'],  'FontSize', '10', 'Position', [0 900 78 925]);    % From, rotated, output below
        add_block([mdl '/Goto6'],  [mdl '/_tpl_Goto'],  'FontSize', '10', 'Position', [100 900 132 940]); % Goto, rotated, input above
        add_block([mdl '/Goto14'], [mdl '/_tpl_GotoH'], 'FontSize', '10', 'Position', [200 900 290 924]); % Goto, horizontal
        add_block([mdl '/Gain4'],  [mdl '/_tpl_Gain'],  'ShowName', 'off', 'Position', [300 900 330 930]); % the original model's unity gain, name hidden
        % --- electrical wiring right of the transformer: the whole return rail (one line object
        %     hanging on the transformer's lower secondary terminal), then everything the old
        %     devices and meters were wired with. The community side of the live rail (the plain
        %     line from meas cur1 to the first line section) goes with that line section's
        %     terminals, so nothing here depends on which of meas cur1's two terminals it is on.
        tr = [mdl '/Linear Transformer'];
        lt = get_param(tr, 'LineHandles');
        if lt.RConn(4) ~= -1, delete_line(lt.RConn(4)); end   % the rail's trunk starts on this port: the whole rail goes
        reused = {'PV', 'Battery', 'House 1', 'House 3', 'Series RLC Branch', 'Series RLC Branch1', ...
                  'Series RLC Branch2', 'Series RLC Branch3', 'Voltage Measurement2', 'Voltage Measurement3', 'Voltage Measurement4', ...
                  'meas cur2', 'meas cur3', 'meas cur5'};
        oldWired = reused;                 % the paper's fourth line section stays too: it becomes Feeder_4
        % Every electrical line that touches an old device, meter or line section belongs to the
        % old community wiring only (checked against EC.slx: no line that must stay ends on one
        % of these blocks). Each terminal's own segment is deleted, terminal by terminal, in
        % passes until no terminal of these blocks carries a line: when the last branch of a
        % line goes, Simulink folds what is left into a plain line on the remaining terminal,
        % so the passes run out of lines by themselves. The parent and child links of these
        % lines are never followed: on physical connection lines Simulink does not report them
        % as a tree, and walking them is what ran out of memory in the first build.
        n = 1;
        for pass = 1:20
            n = 0;
            for b = oldWired
                blk = [mdl '/' b{1}];
                for kind = {'LConn', 'RConn'}
                    lh = get_param(blk, 'LineHandles');
                    for ii = 1:numel(lh.(kind{1}))
                        lhNow = get_param(blk, 'LineHandles');   % re-read: the previous delete may have folded this line
                        h = lhNow.(kind{1})(ii);
                        if h ~= -1 && ishandle(h), delete_line(h); n = n + 1; end
                    end
                end
            end
            if n == 0, break; end
        end
        assert(n == 0, 'the old electrical wiring was still there after %d passes', pass);
        for b = oldWired
            deleteLinesOf([mdl '/' b{1}]);   % what is left are plain signal lines to blocks deleted below
        end
        deleteDangling(mdl);         % signal stubs only; the electrical wiring is checked below through LineHandles
        % --- the transformer side must be untouched (read from LineHandles only)
        lt = get_param(tr, 'LineHandles');
        assert(all(lt.LConn(1:2) ~= -1) && all(lt.RConn(1:3) ~= -1), ...
            'the clean-up cut the transformer primary, Vsec+ or centre-tap wiring (LConn %s, RConn %s)', ...
            mat2str(lt.LConn), mat2str(lt.RConn));
        assert(lt.RConn(4) == -1, 'the return rail is still attached to the transformer');
        lg = get_param([mdl '/Ground1'], 'LineHandles');
        assert(lg.LConn(1) ~= -1, 'the centre-tap ground lost its line (LConn %s)', mat2str(lg.LConn));
        lv = get_param([mdl '/Voltage Measurement'], 'LineHandles');
        assert(lv.LConn(1) ~= -1 && lv.Outport(1) ~= -1, ...
            'the Vsec meter lost its + terminal or its signal line (LConn %s, Outport %s)', mat2str(lv.LConn), mat2str(lv.Outport));
        assert(lv.LConn(2) == -1, 'the Vsec meter is still on the old return rail (LConn %s)', mat2str(lv.LConn));
        % meas cur1 keeps the terminal on the Vsec node and its signal line; the other terminal,
        % whichever of the two Simulink reports it as, is free for Feeder_1 (wired in step 10)
        lm = get_param([mdl '/meas cur1'], 'LineHandles');
        assert(sum([lm.LConn(:); lm.RConn(:)] ~= -1) == 1 && lm.Outport(1) ~= -1, ...
            'meas cur1 is not wired as expected: one terminal on the Vsec node, one free, signal line kept (LConn %s, RConn %s, Outport %s)', ...
            mat2str(lm.LConn), mat2str(lm.RConn), mat2str(lm.Outport));
        l4 = get_param([mdl '/meas cur4'], 'LineHandles');
        assert(l4.LConn(1) ~= -1 && l4.RConn(1) ~= -1, 'meas cur4 (primary side) was cut (LConn %s, RConn %s)', mat2str(l4.LConn), mat2str(l4.RConn));
        l1 = get_param([mdl '/Voltage Measurement1'], 'LineHandles');
        assert(all(l1.LConn ~= -1), 'Voltage Measurement1 (primary side) was cut (LConn %s)', mat2str(l1.LConn));
        for b = reused
            l = get_param([mdl '/' b{1}], 'LineHandles');
            assert(all(l.LConn == -1) && all(l.RConn == -1), '%s still has electrical wiring', b{1});
        end
        % --- the signal side: the old drive chains, the BMS at the root (now inside BMS_Hx),
        %     the 'To workspace' group and the tags they used
        deleteIfExists(blockByPattern(mdl, '^Partial\s+Shading$'));
        deleteIfExists(blockByPattern(mdl, '^Complex to\s+Magnitude-Angle1$'));
        for nm = {'Product', 'Gain', 'Gain1', 'Gain2', 'Gain3', 'Gain4', 'Gain6', 'Constant3', ...
                  'Battery_Control', 'Magnitude-Angle to Complex', 'Subsystem', ...
                  'Terminator1', 'Terminator2', 'Terminator3', 'Scope', 'Scope1', 'Scope2', ...
                  'To Workspace', 'To Workspace1', 'To Workspace2', 'To Workspace3', 'To Workspace4', ...
                  'To Workspace5', 'To Workspace6', 'To Workspace7', 'To Workspace8', ...
                  'From1', 'From3', 'From4', 'From8', 'From9', 'From10', 'From11', 'From12', 'From13', 'From14', 'From15', ...
                  'From23', 'From25', 'Control signal decides when to perform battery control i.e. between ', ...
                  'Goto1', 'Goto3', 'Goto6', 'Goto7', 'Goto8', 'Goto10', 'Goto11', 'Goto14', 'Goto15', 'Goto17', ...
                  'Goto18', 'Goto19', 'Goto20'}
            deleteIfExists([mdl '/' nm{1}]);
        end
        pw = find_system(mdl, 'SearchDepth', 1, 'Regexp', 'on', 'Name', '^Power\s+\(Phasor\)\d$');
        for i = 1:numel(pw), deleteIfExists(pw{i}); end
        deleteDangling(mdl);
        assertNoDangling(mdl);
    end

    function stepScenario()
        scen = [mdl '/Scenario'];
        % --- the sky: sine irradiance clipped at night, constant cell temperature (Ir and Temp tags)
        w = [scen '/Weather'];
        add_block('built-in/Subsystem', w, 'Position', [945 640 1005 690]);
        add_block('simulink/Sources/Sine Wave', [w '/Irradiance_Sine'], ...
            'SineType', 'Time based', 'TimeSource', 'Use simulation time', ...
            'Amplitude', 'prm.G_peak', 'Bias', '0', 'Frequency', 'prm.w_day', 'Phase', 'prm.ph_day', ...
            'SampleTime', '0', 'Position', [40 40 70 70]);
        add_block('simulink/Discontinuities/Saturation', [w '/Sunrise_Sunset_Clip'], ...
            'UpperLimit', 'prm.G_peak', 'LowerLimit', '0', 'Position', [130 40 160 70]);
        add_block('simulink/Signal Routing/Goto', [w '/Goto_Ir'], ...
            'GotoTag', 'Ir', 'TagVisibility', 'global', 'Position', [230 43 290 67]);
        add_block('simulink/Sources/Constant', [w '/CellTemperature'], ...
            'Value', 'prm.T_amb', 'Position', [40 130 70 160]);
        add_block('simulink/Signal Routing/Goto', [w '/Goto_Temp'], ...
            'GotoTag', 'Temp', 'TagVisibility', 'global', 'Position', [230 133 290 157]);
        add_line(w, 'Irradiance_Sine/1', 'Sunrise_Sunset_Clip/1');
        h = add_line(w, 'Sunrise_Sunset_Clip/1', 'Goto_Ir/1');
        nameAndLog(h, 'Irradiance_W_per_m2');
        h = add_line(w, 'CellTemperature/1', 'Goto_Temp/1');
        nameAndLog(h, 'CellTemp_degC');
        % --- the load current, one chain per house group, from that group's own tap voltage.
        % EC.slx works one current out for all the houses from the bus voltage Vsec: Load Data ->
        % Product1 (P/Vsec) -> Math Function1 (conj) -> Gain3 (x2, a peak value) -> Break Alg Loop1
        % -> Gain2 (-1, a drawn current) -> the three outports. A group far down the feeder sits a
        % few volts under Vsec, so a current worked out from Vsec delivers less than the profile
        % there (about 3 % at House 3 just before 18:00 with 50 homes). Each group now has its own
        % copy of that chain, fed by its tap voltage V_Hx and scaled by prm.n_Hx*prm.k_Hx first, so
        % a group draws exactly n*k house-loads whatever the drop along the street; the only
        % approximation left is the short cable inside each home (see step 8).
        lookup = blockByPattern(scen, '^Load Data\s+1-D Lookup Table$');
        mf1    = blockByPattern(scen, '^Math\s+Function1$');
        for b = {[scen '/Product1'], mf1, [scen '/Gain3'], [scen '/Break Alg Loop1'], [scen '/Gain2']}
            deleteBlockAndLines(b{1});
        end
        set_param([scen '/Vsec'], 'Position', [1130 418 1160 432]);   % still feeds the old panel chain; moved out of the new rows' way
        lp = get_param(lookup, 'PortHandles');
        for k = 1:NG
            sfx = sprintf('H%d', k); y = 150 + 65 * (k - 1);
            nm = @(s) sprintf('%s/%s_%s', scen, s, sfx);
            add_block('simulink/Math Operations/Gain', nm('Load_scale'), 'Gain', sprintf('prm.n_%s*prm.k_%s', sfx, sfx), 'Position', [1060 y-15 1130 y+15]);
            add_block('simulink/Signal Routing/From', nm('From_V'), 'GotoTag', ['V_' sfx], 'Position', [1060 y+30 1120 y+50]);
            add_block('simulink/Math Operations/Product', nm('P_over_V'), 'Inputs', '*/', 'Position', [1180 y-20 1210 y+40]);
            add_block('simulink/Math Operations/Math Function', nm('Conj'), 'Operator', 'conj', 'Position', [1260 y-15 1320 y+15]);
            add_block('simulink/Math Operations/Gain', nm('Peak_x2'), 'Gain', '2', 'Position', [1360 y-15 1420 y+15]);
            add_block([scen '/Break Alg Loop2'], nm('Break_Alg_Loop'), 'Position', [1460 y-23 1540 y+23]);
            add_block('simulink/Math Operations/Gain', nm('Drawn'), 'Gain', '-1', 'Position', [1580 y-15 1640 y+15]);   % the original model's -1: a load draws its current
            if k <= 3
                outBlk = sprintf('Load%d_I', k);       % the paper's three outports
                set_param([scen '/' outBlk], 'Position', [1700 y-7 1730 y+7]);
            else
                outBlk = 'Goto_Load4_I';               % House 4 is new: its current leaves through a tag, read above House 4
                add_block('simulink/Signal Routing/Goto', [scen '/Goto_Load4_I'], 'GotoTag', 'Load4_I', 'TagVisibility', 'global', 'Position', [1700 y-10 1790 y+10]);
            end
            gp = get_param(nm('Load_scale'), 'PortHandles');
            add_line(scen, lp.Outport(1), gp.Inport(1), 'autorouting', 'on');     % the lookup's name holds a newline: by handle
            add_line(scen, sprintf('Load_scale_%s/1', sfx),     sprintf('P_over_V_%s/1', sfx));
            add_line(scen, sprintf('From_V_%s/1', sfx),         sprintf('P_over_V_%s/2', sfx), 'autorouting', 'on');
            add_line(scen, sprintf('P_over_V_%s/1', sfx),       sprintf('Conj_%s/1', sfx));
            add_line(scen, sprintf('Conj_%s/1', sfx),           sprintf('Peak_x2_%s/1', sfx));
            add_line(scen, sprintf('Peak_x2_%s/1', sfx),        sprintf('Break_Alg_Loop_%s/1', sfx));
            add_line(scen, sprintf('Break_Alg_Loop_%s/1', sfx), sprintf('Drawn_%s/1', sfx));
            add_line(scen, sprintf('Drawn_%s/1', sfx),          [outBlk '/1']);
        end
        % --- the standard house profile (W, one home with load factor 1) for the per-home battery
        %     controllers and energy shares in BMS_H2, BMS_H3 and BMS_H4
        add_block('simulink/Signal Routing/Goto', [scen '/Goto_P_home'], 'GotoTag', 'P_home', 'TagVisibility', 'global', 'Position', [1060 50 1140 70]);
        gph = get_param([scen '/Goto_P_home'], 'PortHandles');
        add_line(scen, lp.Outport(1), gph.Inport(1), 'autorouting', 'on');
        % --- Scenario still computes the old community-panel current on output 1; nobody uses it
        g = gotoWithTag(mdl, 'PV_I');
        pos = get_param(g, 'Position');
        deleteBlockAndLines(g);
        add_block('simulink/Sinks/Terminator', [mdl '/PV_I_unused'], 'ShowName', 'off', 'Position', pos);
        add_line(mdl, 'Scenario/1', 'PV_I_unused/1');
        % --- Scenario/Goto1 sends the old panel's solar profile to a [P_PV] tag that no From block
        %     reads, in EC.slx as well, so every simulation warned "Matching From not found";
        %     drop the block and its branch (the Solar Data table still feeds the PV_I chain)
        deleteBranchTo(scen, [scen '/Goto1']);
        assert(isempty(find_system(scen, 'SearchDepth', 1, 'BlockType', 'Goto', 'GotoTag', 'P_PV')), ...
            'Scenario still has a Goto with tag P_PV');
    end

    function stepFeeders()
        % The street: the paper's four series RL line sections, with cable values for 50 homes
        % (prm.R_feeder, prm.L_feeder: the paper's 0.1 ohm per section would put House 1 about
        % 30 V under nominal just before 18:00, when all 50 homes draw from the transformer), and
        % the service transformer rated for them (prm.S_tr; its per-unit impedances stay the paper's).
        set_param([mdl '/Linear Transformer'], 'NominalPower', '[prm.S_tr 60]');
        old = {'Series RLC Branch', 'Series RLC Branch1', 'Series RLC Branch2', 'Series RLC Branch3'};
        for i = 1:NG
            f = [mdl '/Feeder_' num2str(i)];
            set_param([mdl '/' old{i}], 'Name', ['Feeder_' num2str(i)]);
            set_param(f, 'BranchType', 'RL', 'Resistance', 'prm.R_feeder', 'Inductance', 'prm.L_feeder');
            set_param(f, 'Orientation', 'right', 'BlockMirror', 'off', 'ShowName', 'off', ...
                'Position', [FEEDER_X(i) 71 FEEDER_X(i)+80 109]);
        end
    end

    function stepDevices()
        set_param([mdl '/PV'], 'Name', 'PV_H2');
        add_block([mdl '/PV_H2'], [mdl '/PV_H3']);
        set_param([mdl '/Battery'], 'Name', 'Battery_H2');
        add_block([mdl '/Battery_H2'], [mdl '/Battery_H4']);
        add_block([mdl '/House 1'], [mdl '/House 2']);
        add_block([mdl '/House 1'], [mdl '/House 4']);
        for k = 1:NG
            L = geom(k);
            set_param([mdl '/' L.house], 'Position', L.housePos);
            if L.withPv
                set_param([mdl '/' L.pv],   'Position', L.pvPos);      % 72 x 45: a small panel above-left of the house, 27 px under the drawn node line
            end
            if L.withBatt
                set_param([mdl '/' L.batt], 'Position', L.battPos);
            end
        end
        for b = {'PV_H2', 'PV_H3', 'Battery_H2', 'Battery_H4', 'House 1', 'House 2', 'House 3', 'House 4'}
            set_param([mdl '/' b{1}], 'ShowName', 'off');
        end
    end

    function stepHomes()
        % Each house block becomes a street of prm.n_Hx homes, Home 1 .. Home N, five to a row.
        % The original house holds one load: In1 -> Controlled Current Source || Snubber, a
        % current meter in the live wire -> Out1, Conn1 (live) on top and Conn2 (return) below.
        % The meter stays and now measures the whole group (IL_x). The source and the snubber
        % become the load of Home 1, behind a short service cable (series RL) and with a voltmeter
        % of its own, and every other home is a copy of Home 1 with its own share of the group's
        % current, prm.w_Hx(i), its own cable length, prm.d_Hx(i), and its own voltage tag
        % V_Hx_i. The shares sum to 1, so the group draws exactly n house-loads and every number
        % of the two-house model scales by n; the homes differ by +/- prm.spread (Home 1 the
        % nearest and lightest, Home N the farthest and heaviest), so their voltages differ, and
        % one scope per house shows them all in RMS volts. Double-click a house, then a home.
        for k = 1:NG
            buildHomes(k);
        end
    end

    function buildHomes(k)
        L = geom(k); house = [mdl '/' L.house]; sfx = L.sfx;
        N = prm.(['n_' sfx]);
        srcBlk  = blockByPattern(house, '^Controlled Current Source\d*$');
        snubBlk = blockByPattern(house, '^Snubber\d*$');
        meter   = blockByPattern(house, '^meas cur\d*$');
        in1 = [house '/In1']; out1 = [house '/Out1']; c1 = [house '/Conn1']; c2 = [house '/Conn2'];
        % --- every line inside goes, terminal by terminal as in step 4 (seven blocks, nothing else in there)
        blks = {srcBlk, snubBlk, meter, in1, out1, c1, c2};
        others = find_system(house, 'SearchDepth', 1, 'FindAll', 'off');
        others = others(~strcmp(others, house));
        assert(numel(others) == 7 && all(ismember(others, blks)), '%s does not hold the seven blocks of the original house (found %d)', L.house, numel(others));
        for pass = 1:10
            n = 0;
            for b = blks
                lh = get_param(b{1}, 'LineHandles');
                for f = fieldnames(lh)'
                    for ii = 1:numel(lh.(f{1}))
                        lhNow = get_param(b{1}, 'LineHandles');
                        h = lhNow.(f{1})(ii);
                        if h ~= -1 && ishandle(h), delete_line(h); n = n + 1; end
                    end
                end
            end
            if n == 0, break; end
        end
        assert(isempty(find_system(house, 'SearchDepth', 1, 'FindAll', 'on', 'Type', 'line')), 'lines were left inside %s', L.house);
        % --- Home 1 holds the original model's load, copied in before anything is turned, so the home's
        %     blocks keep his orientations; the other homes are copies of Home 1 with their own share,
        %     cable and tag (below)
        homeOf = @(i) sprintf('%s/Home %d', house, i);
        add_block('built-in/Subsystem', homeOf(1), 'Position', homePos(1));
        buildHomeInterior(homeOf(1), srcBlk, snubBlk, c1, c2, in1, sfx);
        delete_block(srcBlk); delete_block(snubBlk);         % moved into Home 1 (their lines went above)
        % --- the group's own blocks: Conn1 over the meter at the top left, Out1 beside them, In1 -> Goto [I_cmd]
        set_param(c1,    'Position', [135  20 165  35]);
        set_param(meter, 'Position', [138  90 162 115]);    % where the original model has it: + on top, signal bottom left, - bottom right
        set_param(out1,  'Position', [ 85 150 115 165]);    % down-facing like the original model's: input on top, left of the live trunk
        try
            set_param(in1, 'BlockRotation', '0', 'BlockMirror', 'off');
        catch
            set_param(in1, 'BlockMirror', 'off'); set_param(in1, 'Orientation', 'right');
        end
        set_param(in1, 'Position', [200 20 230 34]);
        gt = [house '/Goto_I_cmd'];
        add_block('simulink/Signal Routing/Goto', gt, 'GotoTag', 'I_cmd', 'TagVisibility', 'local', 'ShowName', 'off', 'Position', [270 17 340 37]);
        [xa, ya] = portXY(in1, 'Outport', 1); [xb, yb] = portXY(gt, 'Inport', 1);
        wireIn(house, port(in1, 'Outport', 1), port(gt, 'Inport', 1), [xa ya; xb yb]);
        [xa, ya] = portXY(c1, 'RConn', 1); [xb, yb] = portXY(meter, 'LConn', 1);
        wireIn(house, port(c1, 'RConn', 1), port(meter, 'LConn', 1), [xa ya; xb yb]);
        [xo, yo] = portXY(meter, 'Outport', 1); [xi, yi] = portXY(out1, 'Inport', 1);
        ym = round((yo + yi) / 2);
        wireIn(house, port(meter, 'Outport', 1), port(out1, 'Inport', 1), [xo yo; xo ym; xi ym; xi yi]);
        % --- the other homes: copies of Home 1 with their own share, cable and tag
        try
            set_param(homeOf(1), 'BlockRotation', '270', 'BlockMirror', 'on');   % down-facing: In1 and Conn1 on top, Conn2 below
        catch
            set_param(homeOf(1), 'BlockMirror', 'off'); set_param(homeOf(1), 'Orientation', 'up'); set_param(homeOf(1), 'BlockMirror', 'on');
        end
        set_param(homeOf(1), 'Position', homePos(1), 'FontSize', '10');   % the turn swaps a block's width and height about its centre; put the box back
        for i = 2:N
            add_block(homeOf(1), homeOf(i), 'Position', homePos(i));
        end
        for i = 1:N
            set_param([homeOf(i) '/Share'], 'Gain', sprintf('prm.w_%s(%d)', sfx, i));
            set_param([homeOf(i) '/Service_drop'], 'Resistance', sprintf('prm.R_drop*prm.d_%s(%d)', sfx, i), ...
                                                   'Inductance', sprintf('prm.L_drop*prm.d_%s(%d)', sfx, i));
            set_param([homeOf(i) '/Goto_V'], 'GotoTag', sprintf('V_%s_%d', sfx, i));
            if ~strcmp(sfx, 'H1'), setHomeIndex([homeOf(i) '/This_home'], i, N); end
            set_param(homeOf(i), 'AttributesFormatString', homeTypeText(sfx, i));   % 'Type 2: 4.0 kW south + 100 Ah' under the block
        end
        % --- the command: From [I_cmd] above each home, one straight wire down into it
        for i = 1:N
            [xi, yi] = portXY(homeOf(i), 'Inport', 1);
            fr = sprintf('%s/From_I_cmd_%d', house, i);
            add_block([mdl '/_tpl_From'], fr, 'GotoTag', 'I_cmd', 'FontSize', '10', 'Position', [xi-25 yi-50 xi+25 yi-25]);
            [xf, yf] = portXY(fr, 'Outport', 1);
            wireIn(house, port(fr, 'Outport', 1), port(homeOf(i), 'Inport', 1), [xf yf; xi yi]);
        end
        % --- the live net: trunk from the meter's - terminal down the left side to the last row's rail and
        %     along it to the last home; a rail per other row off the trunk; a drop per other home off its rail
        R = ceil(N / HG.perRow);
        rowOf   = @(i) ceil(i / HG.perRow);
        firstIn = @(r) (r - 1) * HG.perRow + 1;
        lastIn  = @(r) min(r * HG.perRow, N);
        yRail   = @(r) HG.y0 + (r - 1) * HG.py - 70;
        yRet    = @(r) HG.y0 + (r - 1) * HG.py + HG.h + 40;
        [xt, yt] = portXY(meter, 'RConn', 1);
        [xl, yl] = portXY(homeOf(lastIn(R)), 'LConn', 1);
        wireIn(house, port(meter, 'RConn', 1), port(homeOf(lastIn(R)), 'LConn', 1), [xt yt; xt yRail(R); xl yRail(R); xl yl]);
        for r = 1:R-1
            [xl, yl] = portXY(homeOf(lastIn(r)), 'LConn', 1);
            wireIn(house, port(meter, 'RConn', 1), port(homeOf(lastIn(r)), 'LConn', 1), [xt yRail(r); xl yRail(r); xl yl]);
        end
        for i = 1:N
            r = rowOf(i);
            if i == lastIn(r), continue; end
            [xl, yl] = portXY(homeOf(i), 'LConn', 1);
            wireIn(house, port(meter, 'RConn', 1), port(homeOf(i), 'LConn', 1), [xl yRail(r); xl yl]);
        end
        % --- the return net: Conn2 at the bottom right, trunk up the right side to the first row's rail and
        %     along it to the first home; a rail per other row off the trunk; a drop per other home off its rail
        xr = HG.x0 + (HG.perRow - 1) * HG.px + HG.w + 60;
        set_param(c2, 'Position', [xr-15 yRet(R)+60 xr+15 yRet(R)+75]);
        [xc, yc] = portXY(c2, 'RConn', 1);
        [x1, y1] = portXY(homeOf(1), 'RConn', 1);
        wireIn(house, port(c2, 'RConn', 1), port(homeOf(1), 'RConn', 1), [xc yc; xc yRet(1); x1 yRet(1); x1 y1]);
        for r = 2:R
            [x1, y1] = portXY(homeOf(firstIn(r)), 'RConn', 1);
            wireIn(house, port(c2, 'RConn', 1), port(homeOf(firstIn(r)), 'RConn', 1), [xc yRet(r); x1 yRet(r); x1 y1]);
        end
        for i = 1:N
            r = rowOf(i);
            if i == firstIn(r), continue; end
            [x1, y1] = portXY(homeOf(i), 'RConn', 1);
            wireIn(house, port(c2, 'RConn', 1), port(homeOf(i), 'RConn', 1), [x1 yRet(r); x1 y1]);
        end
        % --- one scope for the homes' voltages: From V_Hx_i -> Mux -> |.| -> /sqrt(2) -> Scope (RMS volts;
        %     the phasor magnitudes are peak values, so 200 V would read 283 without the gain)
        xs = xr + 60; ys = HG.y0;
        add_block('simulink/Signal Routing/Mux', [house '/Mux_V'], 'Inputs', num2str(N), 'ShowName', 'off', 'Position', [xs+130 ys-10 xs+135 ys+22*N+10]);
        for i = 1:N
            fb = sprintf('%s/From_V_%d', house, i);
            add_block('simulink/Signal Routing/From', fb, 'GotoTag', sprintf('V_%s_%d', sfx, i), 'ShowName', 'off', 'Position', [xs ys+22*(i-1) xs+90 ys+22*(i-1)+18]);
            add_line(house, sprintf('From_V_%d/1', i), sprintf('Mux_V/%d', i), 'autorouting', 'on');
        end
        ymid = round(ys + 11 * N);
        add_block('simulink/Math Operations/Complex to Magnitude-Angle', [house '/Volts'], 'Output', 'Magnitude', 'Position', [xs+170 ymid-15 xs+210 ymid+15]);
        add_block('simulink/Math Operations/Gain', [house '/Volts_RMS'], 'Gain', '1/sqrt(2)', 'Position', [xs+250 ymid-15 xs+300 ymid+15]);
        add_block('simulink/Sinks/Scope', [house '/Scope_V_homes'], 'Position', [xs+340 ymid-15 xs+380 ymid+15]);
        add_line(house, 'Mux_V/1', 'Volts/1');
        add_line(house, 'Volts/1', 'Volts_RMS/1');
        add_line(house, 'Volts_RMS/1', 'Scope_V_homes/1');
        addLabel(sprintf('Home voltages of %s in V RMS (the phasor magnitude divided by sqrt(2))', L.house), [xs ys-40 xs+320 ys-24], 10, house);
        labelScope([house '/Scope_V_homes'], sprintf('%s: home voltages (V RMS)', L.house));
        % --- every terminal wired (LineHandles only), no signal stub left
        for b = [{meter, c1, c2}, arrayfun(homeOf, 1:N, 'UniformOutput', false)]
            l = get_param(b{1}, 'LineHandles');
            assert(all(l.LConn ~= -1) && all(l.RConn ~= -1), '%s has an unconnected electrical terminal', b{1});
        end
        assertNoDangling(house);
        try, set_param(house, 'ZoomFactor', 'FitSystem'); catch, end
    end

    function buildHomeInterior(home, srcBlk, snubBlk, c1, c2, in1, sfx)
        % One home, drawn like the original model's house (vertical: live on top, return below):
        %   Conn1 -> Service_drop (the cable, series RL) -> the home node -> Load (Controlled Current
        %   Source) || Snubber -> Conn2;  V_meter across the home node and the return -> Goto [V_Hx_i];
        %   In1 (the group's current command) -> Share (prm.w_Hx(i)) -> Load.
        % The source, the snubber and the three ports are copies of the original model's own blocks, so
        % their orientation and values are his: the source faces up (live terminal on top, command
        % input and return terminal below, the input to the left), the snubber faces down. The cable
        % is a copy of the snubber set to RL. The home node is the wire from the source's live
        % terminal to the voltmeter's + terminal, with the snubber's top hanging off it; the return
        % is the wire from the source's return terminal to the voltmeter's - terminal, with Conn2
        % and the snubber's bottom hanging off its horizontal run. Every tee starts strictly inside
        % a drawn leg, which is what wire() needs to find the wire it branches from.
        add_block(c1,      [home '/Conn1'],        'Position', [135  10 165  25]);
        add_block(snubBlk, [home '/Service_drop'], 'Position', [138  70 162 125], 'ShowName', 'on');
        drop = [home '/Service_drop'];
        set_param(drop, 'BranchType', 'RL');
        set_param(drop, 'Resistance', sprintf('prm.R_drop*prm.d_%s(1)', sfx), ...
                        'Inductance', sprintf('prm.L_drop*prm.d_%s(1)', sfx), 'Measurements', 'None');
        add_block(srcBlk,  [home '/Load'],         'Position', [132 185 168 230], 'ShowName', 'on');
        add_block(snubBlk, [home '/Snubber'],      'Position', [203 185 227 240], 'ShowName', 'on');
        add_block([mdl '/Voltage Measurement'], [home '/V_meter'], 'Position', [270 147 295 171], 'ShowName', 'on', 'FontSize', '10');
        add_block('simulink/Signal Routing/Goto', [home '/Goto_V'], 'GotoTag', sprintf('V_%s_1', sfx), 'TagVisibility', 'global', 'ShowName', 'off', 'Position', [330 149 410 169]);
        ld = [home '/Load']; snub = [home '/Snubber']; vm = [home '/V_meter'];
        % the command column sits right under the source's signal input
        [xin, yin] = portXY(ld, 'Inport', 1);
        add_block('simulink/Math Operations/Gain', [home '/Share'], 'Gain', sprintf('prm.w_%s(1)', sfx), 'Orientation', 'up');
        set_param([home '/Share'], 'Position', [xin-12 285 xin+12 315]);   % the box after the turn (a turn swaps width and height)
        add_block(in1,     [home '/In1'],          'Position', [xin-15 350 xin+15 365]);
        add_block(c2,      [home '/Conn2'],        'Position', [175 310 205 325]);
        % the live column: Conn1 down through the cable to the top of the source
        [xa, ya] = portXY([home '/Conn1'], 'RConn', 1); [xb, yb] = portXY(drop, 'LConn', 1);
        wireIn(home, port([home '/Conn1'], 'RConn', 1), port(drop, 'LConn', 1), [xa ya; xb yb]);
        [xa, ya] = portXY(drop, 'RConn', 1); [xb, yb] = portXY(ld, 'RConn', 1);
        wireIn(home, port(drop, 'RConn', 1), port(ld, 'RConn', 1), [xa ya; xb yb]);
        % the home node: off that column to the voltmeter's + terminal, level with it when that
        % lies within the column, else with a jog just before the meter
        [xv, yv] = portXY(vm, 'LConn', 1);
        yTop = yv;
        if ~(yTop > min(ya, yb) + 5 && yTop < max(ya, yb) - 5), yTop = round((ya + yb) / 2); end
        wireIn(home, port(ld, 'RConn', 1), port(vm, 'LConn', 1), [xb yTop; xv-12 yTop; xv-12 yv; xv yv]);
        [xs, ys] = portXY(snub, 'LConn', 1);
        wireIn(home, port(ld, 'RConn', 1), port(snub, 'LConn', 1), [xs yTop; xs ys]);
        % the return: from the bottom of the source, under the snubber, up to the voltmeter's - terminal;
        % Conn2 and the snubber's bottom hang off the horizontal run
        yBot = 265;
        [xa, ya] = portXY(ld, 'LConn', 1); [xv2, yv2] = portXY(vm, 'LConn', 2);
        wireIn(home, port(ld, 'LConn', 1), port(vm, 'LConn', 2), [xa ya; xa yBot; xv2-12 yBot; xv2-12 yv2; xv2 yv2]);
        [xc, yc] = portXY([home '/Conn2'], 'RConn', 1);
        wireIn(home, port(ld, 'LConn', 1), port([home '/Conn2'], 'RConn', 1), [xc yBot; xc yc]);
        [xs2, ys2] = portXY(snub, 'RConn', 1);
        wireIn(home, port(ld, 'LConn', 1), port(snub, 'RConn', 1), [xs2 yBot; xs2 ys2]);
        % the signals: In1 up through the share gain into the source, the voltmeter out to its tag
        [xa, ya] = portXY([home '/In1'], 'Outport', 1); [xb, yb] = portXY([home '/Share'], 'Inport', 1);
        wireIn(home, port([home '/In1'], 'Outport', 1), port([home '/Share'], 'Inport', 1), [xa ya; xb yb]);
        [xa, ya] = portXY([home '/Share'], 'Outport', 1);
        wireIn(home, port([home '/Share'], 'Outport', 1), port(ld, 'Inport', 1), [xa ya; xin yin]);
        [xa, ya] = portXY(vm, 'Outport', 1); [xb, yb] = portXY([home '/Goto_V'], 'Inport', 1);
        wireIn(home, port(vm, 'Outport', 1), port([home '/Goto_V'], 'Inport', 1), [xa ya; xb yb]);
        % the home's own panel and battery (House 2 and House 3): one display with four numbers,
        % picked out of the group's [Home_data_Hx] vector (panels, batteries, battery %, solar share,
        % one entry per home each); buildHomes sets which home's four entries each copy picks
        if ~strcmp(sfx, 'H1')
            add_block('simulink/Signal Routing/From', [home '/From_Home_data'], 'GotoTag', ['Home_data_' sfx], 'ShowName', 'off', 'Position', [330 200 430 220]);
            add_block('simulink/Signal Routing/Selector', [home '/This_home'], 'ShowName', 'off', 'Position', [460 196 490 224]);
            setHomeIndex([home '/This_home'], 1, prm.(['n_' sfx]));
            add_block('simulink/Sinks/Display', [home '/Panel_Battery_SOC_Share'], 'Position', [520 190 640 230]);
            add_line(home, 'From_Home_data/1', 'This_home/1');
            add_line(home, 'This_home/1', 'Panel_Battery_SOC_Share/1');
            addLabel('panel W, battery W (+ discharging), battery %, solar share % (0 = none)', [330 240 640 256], 9, home);
        end
        for b = {drop, ld, snub, vm, [home '/Conn1'], [home '/Conn2']}
            l = get_param(b{1}, 'LineHandles');
            assert(all(l.LConn ~= -1) && all(l.RConn ~= -1), '%s has an unconnected electrical terminal', b{1});
        end
        assertNoDangling(home);
    end

    function setHomeIndex(sel, i, N)
        % Selector: from the group's 4N-long vector take this home's panel, battery, SOC and share
        idx = sprintf('[%d %d %d %d]', i, N + i, 2*N + i, 3*N + i);
        try
            set_param(sel, 'NumberOfDimensions', '1', 'IndexOptionArray', {'Index vector (dialog)'}, ...
                'IndexParamArray', {idx}, 'InputPortWidth', num2str(4*N));
        catch
            set_param(sel, 'IndexOptions', 'Index vector (dialog)', 'Indices', idx, 'InputPortWidth', num2str(4*N));
        end
    end

    function pos = homePos(i)
        % the i-th home of a group: five to a row, left to right, top to bottom
        col = mod(i - 1, HG.perRow); row = floor((i - 1) / HG.perRow);
        x0 = HG.x0 + col * HG.px; y0 = HG.y0 + row * HG.py;
        pos = [x0 y0 x0+HG.w y0+HG.h];
    end

    function stepPvChains()
        buildPvChain([mdl '/PV_H2'], 'H2');
        buildPvChain([mdl '/PV_H3'], 'H3');
    end

    function stepMeters()
        % the paper has three tap meters of each kind; House 4's are copies of House 3's
        add_block([mdl '/meas cur5'], [mdl '/meas cur_H4']);
        add_block([mdl '/Voltage Measurement4'], [mdl '/Voltage Measurement_H4']);
        oldI = {'meas cur2', 'meas cur3', 'meas cur5', 'meas cur_H4'};
        oldV = {'Voltage Measurement2', 'Voltage Measurement3', 'Voltage Measurement4', 'Voltage Measurement_H4'};
        for k = 1:NG
            L = geom(k);
            im = [mdl '/' L.imeter]; vm = [mdl '/' L.vmeter];
            set_param([mdl '/' oldI{k}], 'Name', L.imeter);
            set_param([mdl '/' oldV{k}], 'Name', L.vmeter);
            % current meter in the tap drop, drawn like the meter inside the original model's houses
            % (BlockRotation 270 + BlockMirror on): + terminal (LConn) on top toward the rail,
            % signal out at the bottom left, - terminal (RConn) at the bottom right toward the
            % house node. The two stored parameters are set directly: 'Orientation' on a block
            % that arrives mirrored (meas cur2/3/5 do) is not guaranteed to land on this pair.
            try
                set_param(im, 'BlockRotation', '270', 'BlockMirror', 'on');
            catch
                % clear the mirror first so 'up' lands on rotation 270 whatever the setter does
                % with an already mirrored block, then mirror
                set_param(im, 'BlockMirror', 'off');
                set_param(im, 'Orientation', 'up');
                set_param(im, 'BlockMirror', 'on');
            end
            set_param(im, 'ShowName', 'off', 'Position', L.imeterPos);
            % voltage meter beside the tap: rotation 0, mirrored, so both terminals are on its
            % right (+ above -) and the signal leaves on its left
            try
                set_param(vm, 'BlockRotation', '0', 'BlockMirror', 'on');
            catch
                set_param(vm, 'BlockMirror', 'off');
                set_param(vm, 'Orientation', 'right');
                set_param(vm, 'BlockMirror', 'on');
            end
            set_param(vm, 'ShowName', 'off', 'Position', L.vmeterPos);
        end
        % The controller was written for Isec, positive when the community exports. I_Hx is positive
        % for current entering the house group when the + terminal (LConn) is the upper one. The
        % sign is read from the real port positions; the tidy drawing relies on the same geometry.
        [xPlus, yPlus]   = portXY([mdl '/' geom(1).imeter], 'LConn', 1);
        [xMinus, yMinus] = portXY([mdl '/' geom(1).imeter], 'RConn', 1);
        [xOut, ~]        = portXY([mdl '/' geom(1).imeter], 'Outport', 1);
        if yPlus < yMinus, impSign = -1; else, impSign = 1; end
        if ~(yPlus < yMinus && xOut < xMinus)
            warning('build_normal_model:meterLayout', ...
                ['%s: unexpected port layout (+ at (%g,%g), signal out at x = %g, - at (%g,%g)); expected + on top, ' ...
                 'signal out bottom left, - bottom right. The signs are still handled; only the drawing is less tidy.'], ...
                geom(1).imeter, xPlus, yPlus, xOut, xMinus, yMinus);
        end
    end

    function stepRails()
        mc1 = [mdl '/meas cur1'];
        tr  = [mdl '/Linear Transformer'];
        % --- live rail: meas cur1 -> Feeder_1 -> tap 1 -> Feeder_2 -> tap 2 -> Feeder_3 -> tap 3 -> Feeder_4 -> tap 4
        wire(port(mc1, freeTerminal(mc1), 1), port([mdl '/Feeder_1'], 'LConn', 1));
        wire(port([mdl '/Feeder_1'], 'RConn', 1), port([mdl '/Feeder_2'], 'LConn', 1));
        wire(port([mdl '/Feeder_2'], 'RConn', 1), port([mdl '/Feeder_3'], 'LConn', 1));
        wire(port([mdl '/Feeder_3'], 'RConn', 1), port([mdl '/Feeder_4'], 'LConn', 1));
        [xf, yf] = portXY([mdl '/Feeder_4'], 'RConn', 1);
        [xt, yt] = portXY([mdl '/' geom(NG).imeter], 'LConn', 1);
        wire(port([mdl '/Feeder_4'], 'RConn', 1), port([mdl '/' geom(NG).imeter], 'LConn', 1), [xf yf; xt yf; xt yt]);
        for k = 1:NG-1
            % a branch off the rail: its start lies on the drawn rail (the feeder terminal's
            % reported offset is along x, so yr is the rail's y) and its first leg is vertical
            [xt, yt] = portXY([mdl '/' geom(k).imeter], 'LConn', 1);
            [~, yr]  = portXY([mdl '/Feeder_' num2str(k)], 'RConn', 1);
            wire(port([mdl '/Feeder_' num2str(k)], 'RConn', 1), port([mdl '/' geom(k).imeter], 'LConn', 1), [xt yr; xt yt]);
        end
        % --- one node line per house: from the meter down, then right to the last device.
        % Simulink reports a physical terminal's Position about 15 px outside the block edge,
        % along the terminal's normal, while the wire attaches about 5 px outside it (read
        % off EC.slx's own line points and the eighth build's screenshot), so every planned
        % coordinate that is not the terminal itself is measured from the block edges in
        % geom(); the ends are fitted to the drawn attach points by wire().
        for k = 1:NG
            L = geom(k);
            im = [mdl '/' L.imeter]; vm = [mdl '/' L.vmeter];
            [xr, yr] = portXY(im, 'RConn', 1);
            yn = L.imeterPos(4) + 30;                       % the node line, 30 px under the current meter's bottom edge
            if L.withBatt, last = L.batt; else, last = L.house; end   % the rightmost device of the group
            [xl, yl] = portXY([mdl '/' last], 'LConn', 1);
            wire(port(im, 'RConn', 1), port([mdl '/' last], 'LConn', 1), [xr yr; xr yn; xl yn; xl yl]);
            if L.withBatt
                [xh, yh] = portXY([mdl '/' L.house], 'LConn', 1);
                wire(port(im, 'RConn', 1), port([mdl '/' L.house], 'LConn', 1), [xh yn; xh yh]);
            end
            if L.withPv
                [xp, yp] = portXY([mdl '/' L.pv], 'LConn', 1);
                wire(port(im, 'RConn', 1), port([mdl '/' L.pv], 'LConn', 1), [xp yn; xp yp]);
            end
            [xv, yv] = portXY(vm, 'LConn', 1);              % + terminal, right edge of the mirrored meter
            xe = L.vmeterPos(3);                            % that edge itself (the reported Position is 15 px outside it)
            % the tee's vertical runs 15 px right of the meter's edge: 10 px right of the node
            % line's own drop, which starts at the current meter's - terminal about 5 px right
            % of that edge (a tee closer to the corner read as hanging off it in the eighth build)
            % (the plan ends at the edge, not at the reported terminal 15 px out, so the last leg
            % is a real horizontal; wire() moves that end onto the drawn attach point)
            wire(port(im, 'RConn', 1), port(vm, 'LConn', 1), [xe+15 yn; xe+15 yv; xe yv]);
        end
        % --- return rail: transformer -> right -> down -> one straight line -> up into the last device
        % The centre-tap ground (Ground1, at x 669..691 in EC.slx) sits just right of the
        % transformer's return terminal, so both drops keep clear of it whatever the reported
        % port positions are: the trunk turns down 30 px past the reported terminal but at
        % least 12 px left of the ground, and the Vsec meter's return rises 31 px left of the
        % meter's box (x = 709, EC.slx's own drop, in line with the Vsec+ vertical at 708 and
        % 18 px right of the ground) but never closer than 8 px to the ground.
        [x4, y4] = portXY(tr, 'RConn', 4);
        pg = get_param([mdl '/Ground1'], 'Position');
        xDown = min(x4 + 30, pg(1) - 12);
        assert(xDown > x4, 'the return rail has no room between the transformer terminal (x = %g) and Ground1 (x = %g)', x4, pg(1));
        Lend = geom(NG);                                   % the rightmost device of the street ends the trunk
        if Lend.withBatt, lastName = Lend.batt; else, lastName = Lend.house; end
        lastDev = [mdl '/' lastName];
        [xb, yb] = portXY(lastDev, 'RConn', 1);
        wire(port(tr, 'RConn', 4), port(lastDev, 'RConn', 1), [x4 y4; xDown y4; xDown Y_RAIL_BOTTOM; xb Y_RAIL_BOTTOM; xb yb]);
        [xs, ys] = portXY([mdl '/Voltage Measurement'], 'LConn', 2);   % Vsec meter, - terminal (reported 15 px left of the box)
        vsPos = get_param([mdl '/Voltage Measurement'], 'Position');     % [740 298 765 322] in EC.slx
        xUp = max(vsPos(1) - 31, pg(3) + 8);
        wire(port(tr, 'RConn', 4), port([mdl '/Voltage Measurement'], 'LConn', 2), [xUp Y_RAIL_BOTTOM; xUp ys; xs ys]);
        for k = 1:NG
            L = geom(k);
            devs = {L.house};
            if L.withPv,   devs = [{L.pv}, devs]; end
            if L.withBatt, devs = [devs, {L.batt}]; end
            for d = devs
                if strcmp(d{1}, lastName), continue; end       % that one is the end of the trunk
                % a straight drop from the rail into the device's return terminal (the panel's
                % terminal sits at three quarters of its width, so the drop clears the Ipv tag
                % under its signal port by about 14 px)
                [xd, yd] = portXY([mdl '/' d{1}], 'RConn', 1);
                wire(port(tr, 'RConn', 4), port([mdl '/' d{1}], 'RConn', 1), [xd Y_RAIL_BOTTOM; xd yd]);
            end
            [~, ym] = portXY([mdl '/' L.vmeter], 'LConn', 2);    % - terminal, right edge
            xe = L.vmeterPos(3);                                 % the edge itself, as above
            % the return drops 25 px right of the meter's edge: 10 px right of the + tee's
            % vertical above it, 11 px left of the Ipv tag and 15 px left of the panel (House
            % 2, 3) or the house (House 1, 4), whose left edges sit 40 px right of the meter's
            wire(port(tr, 'RConn', 4), port([mdl '/' L.vmeter], 'LConn', 2), [xe+25 Y_RAIL_BOTTOM; xe+25 ym; xe ym]);
        end
        % every electrical terminal on the rails must now be wired (read from LineHandles only)
        mustBeWired = {'Linear Transformer', 'Ground1', 'Voltage Measurement', 'meas cur1', 'Feeder_1', 'Feeder_2', 'Feeder_3', 'Feeder_4'};
        for k = 1:NG
            L = geom(k);
            mustBeWired = [mustBeWired, {L.imeter, L.vmeter, L.house}]; %#ok<AGROW>
            if L.withPv,   mustBeWired = [mustBeWired, {L.pv}];   end %#ok<AGROW>
            if L.withBatt, mustBeWired = [mustBeWired, {L.batt}]; end %#ok<AGROW>
        end
        for b = mustBeWired
            l = get_param([mdl '/' b{1}], 'LineHandles');
            assert(all(l.LConn ~= -1) && all(l.RConn ~= -1), '%s has an unconnected electrical terminal', b{1});
        end
        noteLooseWires(mdl);
        assertNoDangling(mdl);
    end

    function stepDeviceTags()
        for k = 1:NG
            L = geom(k);
            % the load: From LoadK_I -> unity gain (the original model's injection point) -> house
            inputChain(L.house, ['Load' num2str(k) '_I'], ['Load_in_H' num2str(k)], '10', 32);   % 64 px box: 10 px clear of the panel's right edge
            outputTag(L.house, ['IL' num2str(k)], 40, 16, '10');
            % meter tags
            meterTags(k);
            if L.withBatt
                inputChain(L.batt, ['Battery_I_' L.sfx], ['Battery_in_' L.sfx], '8');   % '[Battery_I_H2]' in a 78 px box
                outputTag(L.batt, ['Ibatt_' L.sfx], 40, 34, '9');
            end
            if L.withPv
                outputTag(L.pv,   ['Ipv_' L.sfx], 30, 22, '8');    % narrow: the panel's return drop is about 14 px right of the tag
            end
        end
    end

    function stepScopesCombine()
        sc = [mdl '/Scopes'];
        % the original model's To Workspace blocks wrote at every solver step; the 1 s logging replaces them
        tw = find_system(sc, 'SearchDepth', 1, 'BlockType', 'ToWorkspace');
        for i = 1:numel(tw), deleteBranchTo(sc, tw{i}); end
        % community quantities are now sums over the houses that have the device; states are shown per house
        replaceFrom(sc, 'Ipv',         {'Ipv_H2', 'Ipv_H3'},     'Add', '',           false);
        replaceFrom(sc, 'Ibattery',    {'Ibatt_H2', 'Ibatt_H4'}, 'Add', '',           false);
        replaceFrom(sc, 'Battery_SOC', {'SOC_H2', 'SOC_H4'},     'Mux', 'SOC',        true);
        replaceFrom(sc, 'Battery_Ah',  {'Ah_H2', 'Ah_H4'},       'Mux', 'Battery_Ah', true);
        % the paper adds the three house currents IL1 + IL2 + IL3 for Power_Load; House 4 joins them
        set_param([sc '/Add1'], 'Inputs', '++++');
        add_block('simulink/Signal Routing/From', [sc '/From_IL4'], 'GotoTag', 'IL4', 'ShowName', 'off', 'Position', [20 276 60 304]);
        add_line(sc, 'From_IL4/1', 'Add1/4', 'autorouting', 'on');
        % line names as the Phase 2 export expects them
        renameLine(sc, 'Power_from_PV',      'Power_PV');
        renameLine(sc, 'Power_from_Grid',    'Power_Secondary');
        renameLine(sc, 'Power_from_battery', 'Power_battery');
    end

    function stepScopesPower()
        sc = [mdl '/Scopes'];
        pq  = blockByPattern(sc, PQ_PATTERN);   % full path incl. the newline in the block name
        sel = [sc '/Selector'];
        % rows: voltage tag, current tag, power tag. Each house is measured with its own tap voltage.
        rows = { 'V_H1', 'IL1',      'P_load_H1'; ...
                 'V_H1', 'I_H1',     'P_net_H1'; ...
                 'V_H2', 'IL2',      'P_load_H2'; ...
                 'V_H2', 'Ipv_H2',   'P_pv_H2_meas'; ...
                 'V_H2', 'Ibatt_H2', 'P_batt_H2'; ...
                 'V_H2', 'I_H2',     'P_net_H2'; ...
                 'V_H3', 'IL3',      'P_load_H3'; ...
                 'V_H3', 'Ipv_H3',   'P_pv_H3_meas'; ...
                 'V_H3', 'I_H3',     'P_net_H3'; ...
                 'V_H4', 'IL4',      'P_load_H4'; ...
                 'V_H4', 'Ibatt_H4', 'P_batt_H4'; ...
                 'V_H4', 'I_H4',     'P_net_H4' };
        y0 = 700;
        for i = 1:size(rows, 1)
            vtag = rows{i, 1}; itag = rows{i, 2}; ptag = rows{i, 3}; y = y0 + 60 * (i - 1);
            add_block('simulink/Signal Routing/From', [sc '/From_V_' ptag], 'GotoTag', vtag, 'ShowName', 'off', 'Position', [40 y-8 100 y+12]);
            add_block('simulink/Signal Routing/From', [sc '/From_I_' ptag], 'GotoTag', itag, 'ShowName', 'off', 'Position', [40 y+22 100 y+42]);
            add_block(pq,  [sc '/PQ_' ptag],  'Position', [160 y-10 200 y+40]);
            add_block(sel, [sc '/Sel_' ptag], 'Position', [240 y+3 270 y+27]);
            if strncmp(ptag, 'P_net', 5)
                % net exchange, import positive (load minus own PV minus own battery)
                add_block('simulink/Math Operations/Gain', [sc '/Sign_' ptag], 'Gain', num2str(-impSign), 'ShowName', 'off', 'Position', [290 y+3 314 y+27]);
                add_block('simulink/Signal Routing/Goto', [sc '/Goto_' ptag], 'GotoTag', ptag, 'TagVisibility', 'global', 'ShowName', 'off', 'Position', [340 y+5 440 y+25]);
                h0 = add_line(sc, ['Sel_' ptag '/1'],  ['Sign_' ptag '/1']);
                set_param(h0, 'Name', '');    % a copied Selector port carries the name 'Power_PV'; clear it here
                h = add_line(sc, ['Sign_' ptag '/1'], ['Goto_' ptag '/1']);
            else
                add_block('simulink/Signal Routing/Goto', [sc '/Goto_' ptag], 'GotoTag', ptag, 'TagVisibility', 'global', 'ShowName', 'off', 'Position', [320 y+5 420 y+25]);
                h = add_line(sc, ['Sel_' ptag '/1'], ['Goto_' ptag '/1']);
            end
            add_line(sc, ['From_V_' ptag '/1'], ['PQ_' ptag '/1']);
            add_line(sc, ['From_I_' ptag '/1'], ['PQ_' ptag '/2']);
            add_line(sc, ['PQ_' ptag '/1'],     ['Sel_' ptag '/1']);
            nameAndLog(h, ptag);
        end
    end

    function stepScopesSeven()
        sc = [mdl '/Scopes'];
        addScope(sc, 'Scope_PV',       {'P_ac_H2', 'P_pv_H2_meas', 'P_ac_H3', 'P_pv_H3_meas'},  [520 700]);
        addScope(sc, 'Scope_Inverter', {'P_dc_H2', 'P_ac_H2', 'P_dc_H3', 'P_ac_H3'},        [520 790]);
        addScope(sc, 'Scope_Load',     {'P_load_H1', 'P_load_H2', 'P_load_H3', 'P_load_H4'}, [520 910]);
        addScope(sc, 'Scope_Battery',  {'P_batt_H2', 'P_batt_H4'},                          [520 1010]);
        addScope(sc, 'Scope_SOC',      {'SOC_H2', 'SOC_H4'},                                [520 1100]);
        % Scope_Grid: the four net exchanges and the transformer power (Selector1 output)
        addScope(sc, 'Scope_Grid',     {'P_net_H1', 'P_net_H2', 'P_net_H3', 'P_net_H4'},    [520 1190], 5);
        add_line(sc, 'Selector1/1', 'Mux_Scope_Grid/5', 'autorouting', 'on');
        % --- the four group voltages: |V_Hx| / sqrt(2) in RMS volts (the phasor magnitudes are peak
        %     values, so a 200 V bus reads 283 on its tag), on one scope and logged as V_H1..V_H4
        for k = 1:NG
            sfx = sprintf('H%d', k); y = 1470 + 50 * (k - 1);
            add_block('simulink/Signal Routing/From', sprintf('%s/From_V_%s_mag', sc, sfx), 'GotoTag', ['V_' sfx], 'ShowName', 'off', 'Position', [40 y-8 100 y+12]);
            add_block('simulink/Math Operations/Complex to Magnitude-Angle', sprintf('%s/Abs_V_%s', sc, sfx), 'Output', 'Magnitude', 'ShowName', 'off', 'Position', [160 y-13 200 y+17]);
            add_block('simulink/Math Operations/Gain', sprintf('%s/RMS_V_%s', sc, sfx), 'Gain', '1/sqrt(2)', 'ShowName', 'off', 'Position', [240 y-13 300 y+17]);
            add_block('simulink/Signal Routing/Goto', sprintf('%s/Goto_V_%s_rms', sc, sfx), 'GotoTag', ['V_' sfx '_rms'], 'TagVisibility', 'global', 'ShowName', 'off', 'Position', [340 y-8 440 y+12]);
            add_line(sc, sprintf('From_V_%s_mag/1', sfx), sprintf('Abs_V_%s/1', sfx));
            add_line(sc, sprintf('Abs_V_%s/1', sfx),      sprintf('RMS_V_%s/1', sfx));
            h = add_line(sc, sprintf('RMS_V_%s/1', sfx),  sprintf('Goto_V_%s_rms/1', sfx));
            nameAndLog(h, ['V_' sfx]);
        end
        addScope(sc, 'Scope_Voltage', {'V_H1_rms', 'V_H2_rms', 'V_H3_rms', 'V_H4_rms'}, [520 1470]);
        addLabel('V_H1 to V_H4: the four group voltages in V RMS (the phasor magnitude, a peak value, divided by sqrt(2))', [40 1436 600 1452], 10, sc);
        labelScope([sc '/Scope_Voltage'], 'Group voltages (V RMS)');
        % the four community lines, found by the Selector each one leaves (a search by name could
        % also hit a line born with a copied port name)
        pairs = {'Selector',  'Power_PV'; 'Selector1', 'Power_Secondary'; 'Selector2', 'Power_Load'; 'Selector3', 'Power_battery'};
        for ii = 1:size(pairs, 1)
            lh = get_param([sc '/' pairs{ii, 1}], 'LineHandles');
            h = lh.Outport(1);
            assert(h ~= -1 && strcmp(get_param(h, 'Name'), pairs{ii, 2}), ...
                'the line leaving Scopes/%s is not named %s', pairs{ii, 1}, pairs{ii, 2});
            logLine(h);
        end
    end

    function stepConfig()
        set_param(mdl, ...
            'StopTime',           'prm.T_end', ...
            'SolverType',         'Variable-step', ...
            'Solver',             'ode23tb', ...
            'MaxStep',            'prm.Ts_out', ... % never step over an output sample (1 s)
            'SaveTime',           'off', ...        % no separate tout: every sigsOut element carries its time
            'SignalLogging',      'on', ...
            'SignalLoggingName',  'sigsOut', ...
            'SaveFormat',         'Dataset', ...
            'OutputOption',       'SpecifiedOutputTimes', ...
            'OutputTimes',        '0:prm.Ts_out:prm.T_end');
    end

    function stepSave()
        for t = {'_tpl_From', '_tpl_Goto', '_tpl_GotoH', '_tpl_Gain'}
            deleteIfExists([mdl '/' t{1}]);
        end
        % the bottom row: Scenario (kept), the three BMS blocks, Scopes, powergui (kept)
        set_param([mdl '/BMS_H2'], 'Position', [640 600 740 660], 'FontSize', '12');
        set_param([mdl '/BMS_H3'], 'Position', [790 600 890 660], 'FontSize', '12');
        set_param([mdl '/BMS_H4'], 'Position', [940 600 1040 660], 'FontSize', '12');
        set_param([mdl '/Scopes'], 'Position', [1110 590 1260 710], 'ShowName', 'on', 'FontSize', '12');
        try   % annotations are cosmetic
            an = find_system(mdl, 'FindAll', 'on', 'SearchDepth', 1, 'Type', 'annotation');
            for h = an(:)'
                nm = get_param(h, 'Name');
                if any(strcmp(nm, {'To workspace', 'BMS'})) || strncmp(nm, 'Control signal', 14)
                    deleteAnnotation(h);
                elseif strcmp(nm, 'Energy Community')
                    set_param(h, 'Position', [1500 30 1700 56]);
                end
            end
        catch
        end
        for k = 1:NG  % one label under each house group; reported, never fatal
            L = geom(k);
            xc = round((L.xLeft + L.xRight) / 2);
            addLabel(sprintf('House %d\n%s', k, groupTypeText(k)), [xc-120 492 xc+120 536], 14);
        end
        try, set_param(mdl, 'ZoomFactor', 'FitSystem'); catch, end
        bad = slantedWires(mdl);
        if opt.Verbose
            fprintf('\n      wires: %d through their points, %d by the point form, %d by the router (inside the houses: %d, %d, %d)', ...
                nWired.points, nWired.point_form, nWired.router, nWiredIn.points, nWiredIn.point_form, nWiredIn.router);
        end
        if ~isempty(bad) || nWired.router > 0 || nWiredIn.router > 0
            if opt.Verbose, fprintf('\n'); end
            if nWired.router > 0
                fprintf('    note: %d wire(s) were drawn by Simulink''s router, not through the planned points\n', nWired.router);
            end
            if nWiredIn.router > 0
                fprintf('    note: %d wire(s) inside the house blocks were drawn by Simulink''s router, not through the planned points (they conduct all the same)\n', nWiredIn.router);
            end
            if ~isempty(routerList)
                fprintf('          %s\n', routerList{:});
            end
            if ~isempty(bad)
                fprintf('    note: %d wire(s) on the root diagram have a diagonal segment (they conduct all the same):\n', numel(bad));
                fprintf('      %s\n', bad{:});
            end
        end
        noteLooseWires(mdl);
        save_system(mdl);
    end

    function stepSmokeTest()
        % --- noon: batteries idle (the controller is off 12:00-18:00), panels at their peak
        ds = runWindow(43000, 43300);
        expected = {'Irradiance_W_per_m2', 'CellTemp_degC', 'P_dc_H2', 'P_ac_H2', 'P_dc_H3', 'P_ac_H3', ...
                    'P_load_H1', 'P_load_H2', 'P_load_H3', 'P_load_H4', 'P_pv_H2_meas', 'P_pv_H3_meas', ...
                    'P_batt_H2', 'P_batt_H4', 'P_net_H1', 'P_net_H2', 'P_net_H3', 'P_net_H4', ...
                    'SOC_H2', 'SOC_H4', 'Ah_H2', 'Ah_H4', ...
                    'Power_PV', 'Power_Secondary', 'Power_Load', 'Power_battery', ...
                    'V_H1', 'V_H2', 'V_H3', 'V_H4', ...
                    'P_pv_H2_homes', 'P_batt_H2_homes', 'P_load_H2_homes', 'P_net_H2_homes', 'SOC_H2_homes', 'Solar_share_H2_homes', ...
                    'P_pv_H3_homes', 'P_batt_H3_homes', 'P_load_H3_homes', 'P_net_H3_homes', 'SOC_H3_homes', 'Solar_share_H3_homes', ...
                    'P_pv_H4_homes', 'P_batt_H4_homes', 'P_load_H4_homes', 'P_net_H4_homes', 'SOC_H4_homes', 'Solar_share_H4_homes'};
        missing = setdiff(expected, ds.getElementNames);
        if ~isempty(missing)
            error('these signals are not logged: %s', strjoin(missing, ', '));
        end
        last = @(nm) lastOf(ds, nm);
        t = ds.get('P_ac_H3').Values.Time(end);
        exp3 = pvExpected('H3', t);
        exp2 = pvExpected('H2', t);
        check('P_ac_H3', last('P_ac_H3'), exp3, 0.02);
        check('P_ac_H2', last('P_ac_H2'), exp2, 0.02);
        pvMeas = last('Power_PV');
        % Power_PV is the paper's product with the bus voltage Vsec; the panels deliver at their own tap
        % voltage, which the export lifts above Vsec by up to the 10 % band, so it reads that much lower
        check('Power_PV (measured on the bus) vs P_ac_H3 + P_ac_H2', abs(pvMeas), exp3 + exp2, 0.12);
        HPT = double(evalin('base', 'HPT_1min'));   % int32 in the .mat; interp1 needs float x
        HPD = double(evalin('base', 'HPD_1min'));
        check('P_load_H3', abs(last('P_load_H3')), prm.n_H3 * prm.k_H3 * interp1(HPT, HPD, t), 0.05);
        check('P_load_H1', abs(last('P_load_H1')), prm.n_H1 * prm.k_H1 * interp1(HPT, HPD, t), 0.05);
        check('P_load_H4', abs(last('P_load_H4')), prm.n_H4 * prm.k_H4 * interp1(HPT, HPD, t), 0.05);
        if abs(last('P_batt_H2')) > 20
            error('the batteries of House 2 are active at noon (P_batt_H2 = %.0f W); the controller should be off 12:00-18:00', last('P_batt_H2'));
        end
        % House 4's batteries have no panel: they charge at prm.I_charge while the controller is off
        chgWant = sum(prm.Ichg_H4) * last('V_H4');
        if abs(abs(last('P_batt_H4')) - chgWant) > max(100, 0.10 * chgWant)
            error(['P_batt_H4 = %.0f W just after noon, expected about %.0f W (minus = charging): %d batteries at prm.I_charge = %g A. ' ...
                   'The midday charge in BMS_H4 is not reaching Battery_H4.'], last('P_batt_H4'), -chgWant, nnz(prm.Ichg_H4), prm.I_charge);
        end
        % every tap meter must agree with what is behind it: load minus own panels minus own batteries
        for sx = {'H2', 'H3', 'H4'}
            bal_k = sx{1}; bal_L = geom(str2double(bal_k(2)));
            bal_want = last(['P_load_' bal_k]); bal_size = abs(bal_want);
            if bal_L.withPv
                bal_want = bal_want - last(['P_pv_' bal_k '_meas']);  bal_size = bal_size + abs(last(['P_pv_' bal_k '_meas']));
            end
            if bal_L.withBatt
                bal_want = bal_want - last(['P_batt_' bal_k]);        bal_size = bal_size + abs(last(['P_batt_' bal_k]));
            end
            if abs(last(['P_net_' bal_k]) - bal_want) > max(300, 0.03 * bal_size)
                error('P_net_%s = %.0f W at noon, but its load minus its panels minus its batteries is %.0f W', bal_k, last(['P_net_' bal_k]), bal_want);
            end
        end
        netWant = last('P_load_H3') - last('P_pv_H3_meas');   % House 3 has no battery: load minus panels, negative = export
        if abs(netWant) > 500 && sign(last('P_net_H3')) ~= sign(netWant)
            error(['P_net_H3 = %.0f W at noon but House 3''s load minus its panels is %.0f W. Either the tap current meter ' ...
                   'or the tap voltage meter of House 3 has its terminals the other way round.'], last('P_net_H3'), netWant);
        end
        % the group voltages: RMS volts at the four taps, within the 10 % EN 50160 allows (the street exports
        % at noon, so they sit above prm.V_nom; a reading near 283 means the sqrt(2) is missing)
        for k = 1:NG
            check(sprintf('V_H%d (RMS at the tap, 10 %% of prm.V_nom, EN 50160)', k), last(sprintf('V_H%d', k)), prm.V_nom, 0.10);
        end
        if opt.Verbose, fprintf('\n'); end
        fprintf('    check at t = %d s: P_ac_H3 = %.0f W, P_ac_H2 = %.0f W, Power_PV = %.0f W, P_load_H3 = %.0f W, P_net_H3 = %.0f W\n', ...
            round(t), last('P_ac_H3'), last('P_ac_H2'), pvMeas, last('P_load_H3'), last('P_net_H3'));
        fprintf('    voltages at t = %d s: V_H1 = %.1f V, V_H2 = %.1f V, V_H3 = %.1f V, V_H4 = %.1f V (RMS; %d + %d + %d + %d homes of type 1, 2, 3, 4)\n', ...
            round(t), last('V_H1'), last('V_H2'), last('V_H3'), last('V_H4'), prm.n_H1, prm.n_H2, prm.n_H3, prm.n_H4);
        % --- 10:00: batteries on. Every home with a battery that is neither empty nor full holds its
        %     own exchange at zero; the others (no battery, or a battery at SOC_max or SOC_min) trade
        %     with the grid, so the group's P_net is no longer zero. The group meter must agree with
        %     the sum over the homes.
        ds = runWindow(36000, 36300);
        last = @(nm) lastOf(ds, nm);
        t = ds.get('P_net_H3').Values.Time(end);
        nBal = 0; nBatt = 0;
        for sx = {'H2', 'H3', 'H4'}
            k = sx{1};
            netHomes = last(['P_net_' k '_homes']);  socHomes = last(['SOC_' k '_homes']);
            loadHomes = last(['P_load_' k '_homes']);
            pnet = last(['P_net_' k]);
            tolG = max(300, 0.03 * abs(last(['P_load_' k])));
            if abs(pnet - sum(netHomes)) > tolG
                error(['P_net_%s = %.0f W at 10:00 on the meter, but the homes add up to %.0f W. The per-home battery ' ...
                       'currents are not reaching the group battery block (Battery_I_%s), or the tap meter''s sign is reversed.'], ...
                    k, pnet, sum(netHomes), k);
            end
            hasB = prm.(['AH_' k]) > 0;
            if any(socHomes(hasB) < prm.SOC_min - 0.5 | socHomes(hasB) > prm.SOC_max + 0.5)
                error('a battery of House %s is outside %g..%g %% at 10:00 (SOC %s)', k(2), prm.SOC_min, prm.SOC_max, mat2str(round(socHomes(hasB), 1)));
            end
            battHomes = last(['P_batt_' k '_homes']);
            free = hasB & socHomes > prm.SOC_min + 0.5 & socHomes < prm.SOC_max - 0.5 ...   % batteries with room both ways
                 & abs(battHomes) < 0.95 * prm.(['Imax_' k]) * prm.V_nom;                 % and below their current limit
            bad = find(free & abs(netHomes) > max(50, 0.05 * loadHomes));
            if ~isempty(bad)
                error(['House %s, home(s) %s: the battery has room but the home still trades %s W with the grid at 10:00. ' ...
                       'The per-home battery controller in BMS_%s is not balancing.'], k(2), mat2str(bad), mat2str(round(netHomes(bad))), k);
            end
            nBal = nBal + nnz(free); nBatt = nBatt + nnz(hasB);
        end
        soc = last('SOC_H2');
        if any(prm.AH_H2 > 0) && ~(soc > 0 && soc < 100)
            error('SOC_H2 = %.1f %% at 10:00, outside 0..100', soc);
        end
        for k = 1:NG
            check(sprintf('V_H%d at 10:00 (RMS at the tap, 10 %% of prm.V_nom, EN 50160)', k), last(sprintf('V_H%d', k)), prm.V_nom, 0.10);
        end
        fprintf('    battery check at t = %d s: P_net_H2 = %.0f W, P_net_H3 = %.0f W, P_net_H4 = %.0f W (the homes add up), %d of %d batteries balancing their home, the rest full or empty, SOC_H2 = %.1f %%, SOC_H4 = %.1f %%, V_H4 = %.1f V\n', ...
            round(t), last('P_net_H2'), last('P_net_H3'), last('P_net_H4'), nBal, nBatt, soc, last('SOC_H4'), last('V_H4'));
    end

    function v = lastOf(ds, nm)
        % the last sample of a logged signal, as a row (one entry per home for the *_homes vectors)
        d = ds.get(nm).Values.Data;
        if ndims(d) == 3, v = reshape(d(:, :, end), 1, []); else, v = d(end, :); end
    end

    function ty_txt = homeTypeText(ty_s, ty_i)
        % The type written under a home on the canvas: 1 grid only, 2 solar and battery, 3 solar
        % and no battery, 4 battery and no solar. Read from the home's own entries, so a list
        % edited by hand in microgrid_params.m still shows what each home really has.
        ty_p = 0; ty_a = 0; ty_w = 'south';
        if isfield(prm, sprintf('Ppv_%s', ty_s))
            ty_p = prm.(['Ppv_' ty_s])(ty_i);
            ty_w = {'west', 'south', 'east'}; ty_w = ty_w{prm.(['dir_' ty_s])(ty_i) + 2};
        end
        if isfield(prm, sprintf('AH_%s', ty_s))
            ty_a = prm.(['AH_' ty_s])(ty_i);
        end
        if ty_p > 0 && ty_a > 0
            ty_txt = sprintf('Type 2: %.1f kW %s + %g Ah', ty_p/1000, ty_w, ty_a);
        elseif ty_p > 0
            ty_txt = sprintf('Type 3: %.1f kW %s, no battery', ty_p/1000, ty_w);
        elseif ty_a > 0
            ty_txt = sprintf('Type 4: %g Ah, no panel', ty_a);
        else
            ty_txt = 'Type 1: grid only';
        end
    end

    function ty_txt = groupTypeText(ty_k)
        % The line under a house on the root canvas: its type and how many homes it holds
        % ('Type 4, grid + battery: 5 homes'), or the count of each type if its lists were mixed by hand.
        ty_s = ['H' num2str(ty_k)]; ty_n = prm.(['n_' ty_s]);
        ty_p = false(1, ty_n); ty_a = false(1, ty_n);
        if isfield(prm, sprintf('Ppv_%s', ty_s))
            ty_p = prm.(['Ppv_' ty_s]) > 0;
        end
        if isfield(prm, sprintf('AH_%s', ty_s))
            ty_a = prm.(['AH_' ty_s]) > 0;
        end
        ty_c = [nnz(~ty_p & ~ty_a), nnz(ty_p & ty_a), nnz(ty_p & ~ty_a), nnz(~ty_p & ty_a)];
        ty_what = {'grid only', 'grid + solar + battery', 'grid + solar', 'grid + battery'};
        if nnz(ty_c) == 1
            ty_txt = sprintf('Type %d, %s: %d homes', find(ty_c), ty_what{find(ty_c)}, ty_n);
        else
            ty_parts = arrayfun(@(j) sprintf('Type %d: %d', j, ty_c(j)), find(ty_c), 'UniformOutput', false);
            ty_txt = [strjoin(ty_parts, ', ') ' homes'];
        end
    end

    function pw = pvExpected(k, t)
        % the panels of group k at time t, worked out from prm alone (the same equations as PV_Hx)
        x = prm.w_day * t + prm.ph_day;
        Gsun = prm.G_peak * max(0, sin(x));
        Tf = 1 + prm.gamma_T * (prm.T_amb - 25);
        dc = prm.(['Ppv_' k]) * prm.(['soil_' k]) .* prm.(['face_' k]) .* (1 + prm.(['skw_' k]) * cos(x)) * (Gsun/1000) * Tf;
        pw = sum(min(prm.(['Prat_' k]), dc * prm.eta_inv));
    end

    function stepFullCheck()
        in = Simulink.SimulationInput(mdl);
        in = in.setModelParameter('ReturnWorkspaceOutputs', 'on');
        simOut = sim(in);
        ds = simOut.sigsOut;
        v = @(nm) ds.get(nm).Values;
        at = @(nm, s) sampleAt(v(nm), s);
        tt = v('P_ac_H3').Time;
        night = tt < 4*3600 | tt > 20*3600;
        fprintf('\n    ---- acceptance table (full day) ----\n');
        fprintf('    rows on the output grid        : %d (expect %d)\n', numel(tt), numel(0:prm.Ts_out:prm.T_end));
        fprintf('    homes of type 1, 2, 3, 4       : %d + %d + %d + %d\n', prm.n_H1, prm.n_H2, prm.n_H3, prm.n_H4);
        pac3 = pvExpected('H3', 43200);
        pac2 = pvExpected('H2', 43200);
        fprintf('    P_ac_H3 at 12:00               : %.0f W (expect %.0f)\n', at('P_ac_H3', 43200), pac3);
        fprintf('    P_ac_H2 at 12:00               : %.0f W (expect %.0f)\n', at('P_ac_H2', 43200), pac2);
        fprintf('    PV at night (max |P_ac|)       : %.3f W (expect 0)\n', max(abs([v('P_ac_H3').Data(night); v('P_ac_H2').Data(night)])));
        fprintf('    Power_PV at 12:00              : %.0f W (expect ~%.0f)\n', at('Power_PV', 43200), pac3 + pac2);
        fprintf('    P_net_H3 at 12:01 / 15:00      : %.0f / %.0f W (panels and no battery: export around noon)\n', at('P_net_H3', 43260), at('P_net_H3', 54000));
        fprintf('    P_net_H3 at 03:00 / 21:00      : %.0f / %.0f W (import: no sun and no battery)\n', at('P_net_H3', 10800), at('P_net_H3', 75600));
        fprintf('    P_net_H2 at 03:00 / 21:00      : %.0f / %.0f W (the homes whose battery is empty)\n', at('P_net_H2', 10800), at('P_net_H2', 75600));
        fprintf('    P_batt_H2 at 21:00             : %.0f W (the batteries that still have charge; P_load_H2 = %.0f W)\n', at('P_batt_H2', 75600), at('P_load_H2', 75600));
        fprintf('    P_batt_H4 at 15:00 / 21:00     : %.0f / %.0f W (minus = the midday charge; plus = covering the homes)\n', at('P_batt_H4', 54000), at('P_batt_H4', 75600));
        for sx = {'H2', 'H3', 'H4'}
            k = sx{1};
            sh = v(['Solar_share_' k '_homes']).Data; if ndims(sh) == 3, sh = squeeze(sh(:, :, end))'; else, sh = sh(end, :); end
            sc = v(['SOC_' k '_homes']).Data;        if ndims(sc) == 3, sc = squeeze(sc)'; end
            hasB = prm.(['AH_' k]) > 0;
            fprintf('    House %s own-energy share 24:00 : %s %%\n', k(2), mat2str(round(sh)));
            if any(hasB)
                fprintf('    House %s battery SOC min / max : %.1f / %.1f %% (limits %g and %g)\n', k(2), min(min(sc(:, hasB))), max(max(sc(:, hasB))), prm.SOC_min, prm.SOC_max);
            end
        end
        fprintf('    SOC_H2 min / max               : %.1f / %.1f %% (starts at 80, rises in the morning, falls at night; must stay inside 0..100)\n', min(v('SOC_H2').Data), max(v('SOC_H2').Data));
        fprintf('    SOC_H4 min / max               : %.1f / %.1f %% (falls in the morning, charges 12:00-18:00, falls in the evening)\n', min(v('SOC_H4').Data), max(v('SOC_H4').Data));
        fprintf('    Power_Secondary at 03:00       : %.0f W (House 1 alone, export positive; P_load_H1 = %.0f W)\n', at('Power_Secondary', 10800), at('P_load_H1', 10800));
        fprintf('    Power_Secondary jump at 12:00  : %.0f W (battery schedule, expected)\n', ...
            at('Power_Secondary', 43210) - at('Power_Secondary', 43190));
        for k = 1:NG
            vk = v(sprintf('V_H%d', k)).Data;
            fprintf('    V_H%d min / max                 : %.1f / %.1f V RMS (nominal %g; EN 50160 allows 10 %%)\n', k, min(vk), max(vk), prm.V_nom);
        end
        fprintf('    V_H3 at 17:59                  : %.1f V (the lowest point of the day: every home on the transformer)\n', at('V_H3', 64740));
        fprintf('    -------------------------------------\n');
    end

% ================================================================== builders
    function L = geom(k)
        % positions of one house group (pixels, root diagram)
        L.g = G(k).g; L.withPv = G(k).withPv; L.withBatt = G(k).withBatt; L.sfx = ['H' num2str(k)];
        g = L.g;
        L.house  = ['House ' num2str(k)];
        L.imeter = ['I_meter_' L.sfx];  L.imeterPos = [g+18 104 g+43 128];
        L.vmeter = ['V_meter_' L.sfx];  L.vmeterPos = [g+5 185 g+30 209];
        L.pv = ''; L.batt = '';
        if L.withPv
            L.pv = ['PV_' L.sfx];        L.pvPos = [g+70 185 g+142 230];
            xh = g + 150;                % the house sits right of the panel
        else
            xh = g + 70;                 % no panel: the house sits where the panel would start
        end
        L.housePos = [xh 275 xh+135 375];
        L.xLeft = g - 60; L.xRight = xh + 135;
        if L.withBatt
            L.batt = ['Battery_' L.sfx]; L.battPos = [xh+160 275 xh+295 375];   % 25 px right of the house
            L.xRight = xh + 295;
        end
    end

    function buildPvChain(pv, sfx)
        % Inside the panel block: one panel per home. Irradiance and temperature -> each home's own
        % panel (its size prm.Ppv_Hx and its direction: an east panel gives more in the morning, a
        % west one more in the afternoon, prm.skw_Hx and prm.face_Hx) -> each home's inverter (its
        % own rating prm.Prat_Hx) -> P_ac per home, sent to BMS_Hx and the homes' displays as
        % [P_ac_Hx_homes] -> the group's total -> current phasor (P/V_Hx, conj, x2, Break Alg Loop)
        % like the original Scenario block, then the original model's unity gain and the existing
        % current source. A home with no panel has 0 W in the lists and gives 0 W.
        % Direction: the sky is G*sin(x) over the day (x from 0 at sunrise to pi at sunset); a panel
        % turned east or west sees G*sin(x)*(1 + skw*cos(x))*face. The extra term is 0 at sunrise,
        % noon and sunset, so every panel starts and stops with the sun and agrees with the south
        % one at 12:00 apart from face, and over a whole day it adds nothing: face alone sets the
        % daily loss.
        deleteBlockAndLines([pv '/In1']);              % the panel no longer takes a root input
        y = 420;
        C = @(nm, val, pos) add_block('simulink/Sources/Constant', [pv '/' nm], 'Value', val, 'VectorParams1D', 'on', 'Position', pos);
        add_block('simulink/Signal Routing/From', [pv '/From_Ir'], 'GotoTag', 'Ir', 'Position', [30 y+3 90 y+27]);
        add_block('simulink/Math Operations/Gain', [pv '/Irradiance_pu'], 'Gain', '1/1000', 'Position', [140 y 200 y+30]);
        add_block('simulink/Signal Routing/From', [pv '/From_Temp'], 'GotoTag', 'Temp', 'Position', [30 y+88 90 y+112]);
        add_block('simulink/Sources/Constant', [pv '/T_STC'], 'Value', '25', 'Position', [30 y+135 90 y+165]);
        add_block('simulink/Math Operations/Add', [pv '/T_minus_25'], 'Inputs', '+-', 'Position', [140 y+90 170 y+160]);
        add_block('simulink/Math Operations/Gain', [pv '/Temp_coeff'], 'Gain', 'prm.gamma_T', 'Position', [210 y+110 270 y+140]);
        add_block('simulink/Sources/Constant', [pv '/One'], 'Value', '1', 'Position', [210 y+165 270 y+195]);
        add_block('simulink/Math Operations/Add', [pv '/Temp_derate'], 'Inputs', '++', 'Position', [310 y+110 340 y+180]);
        add_block('simulink/Math Operations/Product', [pv '/Irr_x_Temp'], 'Inputs', '2', 'Position', [400 y+20 430 y+90]);
        % each home's direction: cos(x) of the sun's path, times skw, plus 1
        add_block('simulink/Sources/Sine Wave', [pv '/Sun_cos'], ...
            'SineType', 'Time based', 'TimeSource', 'Use simulation time', ...
            'Amplitude', '1', 'Bias', '0', 'Frequency', 'prm.w_day', 'Phase', 'prm.ph_day + pi/2', ...
            'SampleTime', '0', 'Position', [140 y+230 170 y+260]);
        C('Direction', sprintf('prm.skw_%s', sfx), [140 y+290 220 y+310]);
        add_block('simulink/Math Operations/Product', [pv '/Morning_or_afternoon'], 'Inputs', '**', 'Position', [260 y+235 290 y+295]);
        add_block('simulink/Math Operations/Bias', [pv '/Plus_one'], 'Bias', '1', 'Position', [320 y+250 350 y+280]);
        C('Panel_W', sprintf('prm.Ppv_%s*prm.soil_%s.*prm.face_%s', sfx, sfx, sfx), [400 y+300 480 y+320]);
        add_block('simulink/Math Operations/Product', [pv '/PV_Array'], 'Inputs', '***', 'Position', [520 y+40 560 y+120]);   % one panel per home
        add_block('simulink/Math Operations/Sum', [pv '/P_dc_total'], 'Inputs', '+', 'IconShape', 'rectangular', 'Position', [620 y-80 650 y-50]);
        add_block('simulink/Math Operations/Gain', [pv '/Inverter_eff'], 'Gain', 'prm.eta_inv', 'Position', [650 y+40 730 y+70]);
        C('Inverter_W', sprintf('prm.Prat_%s', sfx), [650 y+120 730 y+140]);
        add_block('simulink/Math Operations/MinMax', [pv '/Inverter_rating'], 'Function', 'min', 'Inputs', '2', 'Position', [780 y+40 810 y+100]);   % each inverter clips at its own rating
        add_block('simulink/Signal Routing/Goto', [pv '/Goto_P_ac_homes'], 'GotoTag', ['P_ac_' sfx '_homes'], 'TagVisibility', 'global', 'Position', [850 y+150 970 y+174]);
        add_block('simulink/Math Operations/Sum', [pv '/P_ac_total'], 'Inputs', '+', 'IconShape', 'rectangular', 'Position', [850 y+45 880 y+75]);
        add_block('simulink/Signal Routing/From', [pv '/From_V'], 'GotoTag', ['V_' sfx], 'Position', [780 y+118 840 y+142]);
        add_block('simulink/Math Operations/Product', [pv '/P_over_V'], 'Inputs', '*/', 'Position', [920 y+40 950 y+110]);
        add_block('simulink/Math Operations/Math Function', [pv '/Conj'], 'Operator', 'conj', 'Position', [1000 y+55 1060 y+85]);
        add_block('simulink/Math Operations/Gain', [pv '/Peak_x2'], 'Gain', '2', 'Position', [1110 y+55 1170 y+85]);
        add_block([mdl '/Scenario/Break Alg Loop2'], [pv '/Break Alg Loop'], 'Position', [1220 y+50 1300 y+90]);
        add_block('simulink/Math Operations/Gain', [pv '/PV_in'], 'Gain', '1', 'Position', [1350 y+55 1380 y+85]);   % injection point, as the original model's
        add_block('simulink/Signal Routing/Goto', [pv '/Goto_P_dc'], 'GotoTag', ['P_dc_' sfx], 'TagVisibility', 'global', 'Position', [700 y-82 790 y-58]);
        add_block('simulink/Signal Routing/Goto', [pv '/Goto_P_ac'], 'GotoTag', ['P_ac_' sfx], 'TagVisibility', 'global', 'Position', [920 y-22 1010 y+2]);
        add_line(pv, 'From_Ir/1',        'Irradiance_pu/1');
        add_line(pv, 'Irradiance_pu/1',  'Irr_x_Temp/1');
        add_line(pv, 'From_Temp/1',      'T_minus_25/1');
        add_line(pv, 'T_STC/1',          'T_minus_25/2');
        add_line(pv, 'T_minus_25/1',     'Temp_coeff/1');
        add_line(pv, 'Temp_coeff/1',     'Temp_derate/1');
        add_line(pv, 'One/1',            'Temp_derate/2');
        add_line(pv, 'Temp_derate/1',    'Irr_x_Temp/2');
        add_line(pv, 'Sun_cos/1',        'Morning_or_afternoon/1', 'autorouting', 'on');
        add_line(pv, 'Direction/1',      'Morning_or_afternoon/2', 'autorouting', 'on');
        add_line(pv, 'Morning_or_afternoon/1', 'Plus_one/1');
        add_line(pv, 'Irr_x_Temp/1',     'PV_Array/1', 'autorouting', 'on');
        add_line(pv, 'Plus_one/1',       'PV_Array/2', 'autorouting', 'on');
        add_line(pv, 'Panel_W/1',        'PV_Array/3', 'autorouting', 'on');
        add_line(pv, 'PV_Array/1',       'Inverter_eff/1', 'autorouting', 'on');
        add_line(pv, 'PV_Array/1',       'P_dc_total/1', 'autorouting', 'on');     % branch
        h = add_line(pv, 'P_dc_total/1', 'Goto_P_dc/1');             nameAndLog(h, ['P_dc_' sfx]);
        add_line(pv, 'Inverter_eff/1',   'Inverter_rating/1');
        add_line(pv, 'Inverter_W/1',     'Inverter_rating/2', 'autorouting', 'on');
        add_line(pv, 'Inverter_rating/1', 'P_ac_total/1');
        add_line(pv, 'Inverter_rating/1', 'Goto_P_ac_homes/1', 'autorouting', 'on');   % branch
        h = add_line(pv, 'P_ac_total/1', 'P_over_V/1');              nameAndLog(h, ['P_ac_' sfx]);
        add_line(pv, 'P_ac_total/1',     'Goto_P_ac/1', 'autorouting', 'on');          % branch
        add_line(pv, 'From_V/1',         'P_over_V/2');
        add_line(pv, 'P_over_V/1',       'Conj/1');
        add_line(pv, 'Conj/1',           'Peak_x2/1');
        add_line(pv, 'Peak_x2/1',        'Break Alg Loop/1');
        add_line(pv, 'Break Alg Loop/1', 'PV_in/1');
        add_line(pv, 'PV_in/1',          'Controlled Current Source/1', 'autorouting', 'on');
    end

    function inputChain(dev, tag, gainName, fs, hw)
        % From <tag> (font size fs, 2*hw px wide, 78 by default) above the device -> unity gain
        % -> the device input, one straight vertical line
        if nargin < 5, hw = 39; end
        d = [mdl '/' dev];
        [xi, yi] = portXY(d, 'Inport', 1);
        fr = [mdl '/From_' tag];
        add_block([mdl '/_tpl_From'], fr, 'GotoTag', tag, 'FontSize', fs, 'Position', [xi-hw 185 xi+hw 210]);
        gn = [mdl '/' gainName];
        add_block([mdl '/_tpl_Gain'], gn, 'Gain', '1', 'Orientation', 'down', 'Position', [xi-15 222 xi+15 252]);
        [xf, yf] = portXY(fr, 'Outport', 1);  [xg1, yg1] = portXY(gn, 'Inport', 1);
        wire(port(fr, 'Outport', 1), port(gn, 'Inport', 1), [xf yf; xg1 yg1]);
        [xg2, yg2] = portXY(gn, 'Outport', 1);
        wire(port(gn, 'Outport', 1), port(d, 'Inport', 1), [xg2 yg2; xi yi]);
    end

    function outputTag(dev, tag, gap, hw, fs)
        % Goto <tag> right below the device output: gap px under the port, 2*hw px wide, font size fs
        d = [mdl '/' dev];
        [xo, yo] = portXY(d, 'Outport', 1);
        gt = [mdl '/Goto_' tag];
        add_block([mdl '/_tpl_Goto'], gt, 'GotoTag', tag, 'TagVisibility', 'global', 'FontSize', fs, 'Position', [xo-hw yo+gap-15 xo+hw yo+gap+25]);
        [xg, yg] = portXY(gt, 'Inport', 1);
        wire(port(d, 'Outport', 1), port(gt, 'Inport', 1), [xo yo; xg yg]);
    end

    function meterTags(k)
        L = geom(k);
        im = [mdl '/' L.imeter]; vm = [mdl '/' L.vmeter];
        % current: the signal leaves at the bottom, next to the - terminal; the tag goes to the free side
        [xo, yo] = portXY(im, 'Outport', 1);
        [xr, ~]  = portXY(im, 'RConn', 1);
        gt = [mdl '/Goto_I_' L.sfx];
        if xo <= xr
            add_block([mdl '/_tpl_GotoH'], gt, 'GotoTag', ['I_' L.sfx], 'BlockMirror', 'on', 'Position', [xo-96 yo xo-46 yo+16]);
        else
            % fallback (signal port on the right): keep the tag above the node line (30 px below the meter's bottom edge)
            add_block([mdl '/_tpl_GotoH'], gt, 'GotoTag', ['I_' L.sfx], 'BlockMirror', 'off', 'Position', [xo+46 yo-4 xo+96 yo+12]);
        end
        [xg, yg] = portXY(gt, 'Inport', 1);
        wire(port(im, 'Outport', 1), port(gt, 'Inport', 1), [xo yo; xo yg; xg yg]);
        % voltage: the signal leaves on the left; the tag sits right there
        [xo, yo] = portXY(vm, 'Outport', 1);
        gv = [mdl '/Goto_V_' L.sfx];
        add_block([mdl '/_tpl_GotoH'], gv, 'GotoTag', ['V_' L.sfx], 'BlockMirror', 'on', 'Position', [xo-55 yo-8 xo-5 yo+8]);
        [xg, yg] = portXY(gv, 'Inport', 1);
        wire(port(vm, 'Outport', 1), port(gv, 'Inport', 1), [xo yo; xg yg]);
    end

    function replaceFrom(sc, oldTag, newTags, kind, lineName, logEach)
        % Replace one From block by several From blocks feeding an Add or a Mux, keep its destination
        f = fromWithTag(sc, oldTag);
        pos = get_param(f, 'Position');
        lh = get_param(f, 'LineHandles');
        dsts = [];
        if lh.Outport(1) ~= -1
            dsts = lineDsts(lh.Outport(1));
            deleteWholeLine(lh, 'Outport', 1);
        end
        delete_block(f);
        n = numel(newTags);
        x = pos(1) - 160; y = pos(2);
        for i = 1:n
            add_block('simulink/Signal Routing/From', sprintf('%s/From_%s', sc, newTags{i}), 'GotoTag', newTags{i}, ...
                'ShowName', 'off', 'Position', [x y+30*(i-1)-8 x+90 y+30*(i-1)+12]);
        end
        comb = sprintf('%s_%s', kind, oldTag);
        switch kind
            case 'Add'
                add_block('simulink/Math Operations/Add', [sc '/' comb], 'Inputs', repmat('+', 1, n), 'ShowName', 'off', ...
                    'Position', [x+120 y-10 x+150 y+30*(n-1)+20]);
            case 'Mux'
                add_block('simulink/Signal Routing/Mux', [sc '/' comb], 'Inputs', num2str(n), 'ShowName', 'off', ...
                    'Position', [x+120 y-10 x+125 y+30*(n-1)+20]);
        end
        for i = 1:n
            h = add_line(sc, sprintf('From_%s/1', newTags{i}), sprintf('%s/%d', comb, i), 'autorouting', 'on');
            if logEach, nameAndLog(h, newTags{i}); end
        end
        ph = get_param([sc '/' comb], 'PortHandles');
        for d = dsts(:)'
            h = add_line(sc, ph.Outport(1), d, 'autorouting', 'on');
            if ~isempty(lineName), set_param(h, 'Name', lineName); end
        end
    end

    function addScope(sc, name, tags, xy, nIn)
        if nargin < 5, nIn = numel(tags); end
        x = xy(1); y = xy(2);
        mx = ['Mux_' name];
        add_block('simulink/Signal Routing/Mux', [sc '/' mx], 'Inputs', num2str(nIn), 'Position', [x+130 y x+135 y+15*nIn+10]);
        add_block('simulink/Sinks/Scope', [sc '/' name], 'Position', [x+190 y+5 x+230 y+35]);
        for i = 1:numel(tags)
            fb = ['From_' name '_' tags{i}];
            add_block('simulink/Signal Routing/From', [sc '/' fb], 'GotoTag', tags{i}, 'ShowName', 'off', ...
                'Position', [x y+22*(i-1) x+90 y+22*(i-1)+18]);    % name hidden: the rows sit 6 px apart
            add_line(sc, [fb '/1'], sprintf('%s/%d', mx, i), 'autorouting', 'on');
        end
        add_line(sc, [mx '/1'], [name '/1']);
    end

% ================================================================== wiring helpers
    function h = port(blk, kind, idx)
        ph = get_param(blk, 'PortHandles');
        h = ph.(kind)(idx);
    end

    function kind = freeTerminal(blk)
        % 'LConn' or 'RConn': the one electrical terminal of a two-terminal block with no line
        lh = get_param(blk, 'LineHandles');
        free = [lh.LConn(:) == -1; lh.RConn(:) == -1];
        assert(numel(free) == 2 && sum(free) == 1, '%s should have exactly one free terminal (LConn %s, RConn %s)', ...
            blk, mat2str(lh.LConn), mat2str(lh.RConn));
        if lh.LConn(1) == -1, kind = 'LConn'; else, kind = 'RConn'; end
    end

    function [x, y] = portXY(blk, kind, idx)
        pos = get_param(port(blk, kind, idx), 'Position');
        x = pos(1); y = pos(2);
    end

    function h = wire(srcH, dstH, pts)
        % Connect two ports (signal or electrical) in wsys (the root, or the subsystem wireIn
        % names). With pts the line is drawn through those
        % points: the first is where it starts (the source port, or a point on the line that
        % port already carries, which makes a branch), the last is the destination port.
        % A fresh line takes its points through set_param (proven on R2024b for the two rails).
        % A branch is different. Simulink keeps a branched line as a tree of segments, each
        % with its own Points, and the planned start of a branch can sit a few pixels off the
        % segment Simulink actually drew (the fifth build stopped on an 8 px gap at House 1's
        % voltage meter), so the start is first moved, along the branch's first leg only, onto
        % the nearest drawn wire that crosses that leg, up to SNAP_MAX px away. Then the branch
        % is tried in this order, each result checked for
        % horizontal-and-vertical segments that start and end where pts says:
        %   1. by ports, then Points (this drew the tap drops correctly in the fourth build,
        %      whose start was on the rail, and a diagonal wherever the start was off the line);
        %   2. the point form add_line(model, pts), which draws exactly through the points and
        %      starts the branch where the first point lies on the existing line; it is kept
        %      only with evidence that it joined (see below), otherwise removed again;
        %   3. Simulink's own router (autorouting on), counted and reported by stepSave.
        % Both ports must report a line afterwards. A wire that is still not
        % horizontal-and-vertical is listed by stepSave; it conducts all the same.
        SNAP_MAX = 40;
        if nargin < 3 || isempty(pts)
            h = addByPorts(srcH, dstH, 'off');
            return;
        end
        assert(lineOf(dstH) == -1, 'wire: %s is already wired', portLabel(dstH));
        trunk = lineOf(srcH);                           % -1 for a fresh line, else the line to branch from
        how = 'points';
        seg = -1; segPts0 = [];                         % the segment a branch starts on, as drawn now
        if trunk ~= -1                                  % a branch: start on the wire it tees off
            % The start moves only along the branch's first leg, onto the nearest drawn wire
            % that crosses that leg (a horizontal for a vertical leg). Moving it sideways as
            % well would let it land on a wire running the same way as the leg, such as the
            % node line's own drop beside the voltage meter, and the branch would then run
            % along that wire instead of teeing off it.
            vert = pts(2, 1) == pts(1, 1);              % first leg vertical (every branch drawn here)
            k = 1 + double(vert);                       % the coordinate that may move: y for a vertical leg
            [q, off, seg] = nearestTee(wsys, pts(1, :), vert);
            if off > SNAP_MAX || (q(k) - pts(2, k)) * (pts(1, k) - pts(2, k)) <= 0
                % no crossing wire within reach, or the one found lies at or beyond the first
                % bend: no orthogonal tee exists there, so the router draws this one
                if opt.Verbose
                    fprintf('\n      wire %s -> %s: no wire crosses the planned start (%g,%g) within reach (nearest %.0f px), left to the router', ...
                        portLabel(srcH), portLabel(dstH), pts(1, 1), pts(1, 2), off);
                end
                how = 'router';
            else
                if opt.Verbose && off > 1
                    fprintf('\n      wire %s -> %s: start moved %.0f px, from (%g,%g) onto the wire at (%g,%g)', ...
                        portLabel(srcH), portLabel(dstH), off, pts(1, 1), pts(1, 2), q(1), q(2));
                end
                pts(1, :) = round(q);
            end
        end
        if ~strcmp(how, 'router')
            addByPorts(srcH, dstH, 'off');
            h = lineOf(dstH);                           % the segment at the destination (a branch's own handle)
            % Simulink's own drawing of the new line shows where it really attaches at each
            % port: the reported port Position can sit several px away (the eighth build sent
            % 17 wires to the router because their planned ends missed the attach points), and
            % the point form only connects an end within 5 px of a port. The planned ends move
            % onto those attach points; a branch keeps its start on the wire it tees off.
            try, q0 = get_param(h, 'Points'); catch, q0 = []; end
            if size(q0, 1) >= 2
                if trunk == -1
                    pts = fitEnds(pts, endNear(q0, srcH), endNear(q0, dstH));
                else
                    pts = fitEnds(pts, [], endNear(q0, dstH));
                end
            end
            try, set_param(h, 'Points', pts); catch, end
            if followsPoints(h, pts)
                % this line is joined at both ends (drawn by ports, through its points); if
                % Simulink still reports it as not connected, that flag says nothing about the
                % wiring of this model and is ignored from here on
                if isLoose(h), looseFlagUnreliable = true; end
            else
                try, delete_line(h); catch, end
                how = 'point form';
                n0 = trunkCount();
                expect = n0 + double(trunk == -1);      % a fresh line adds a root segment, a branch must not
                before = find_system(wsys, 'SearchDepth', 1, 'FindAll', 'on', 'Type', 'line');
                % the segment the branch starts on, as drawn NOW: the attempt by ports above put
                % its own branch point on that segment and deleting the branch need not fold
                % the pieces back, so the segment nearestTee found before may no longer hold
                % the start; look again, and keep the baseline only if the start lies on it
                seg = -1; offNow = inf;
                if trunk ~= -1
                    [~, offNow, seg] = nearestTee(wsys, pts(1, :), pts(2, 1) == pts(1, 1));
                    if offNow > 1, seg = -1; end
                    if seg ~= -1, try, segPts0 = get_param(seg, 'Points'); catch, seg = -1; end, end
                end
                hp = -1;
                try, hp = add_line(wsys, pts); catch, hp = -1; end
                h = lineOf(dstH);
                % The point form never complains: a first point Simulink does not find on the
                % existing line gives a separate line with an open start, joined at the
                % destination only, which would leave that terminal floating. So the new line is
                % accepted only with evidence that it joined: for a branch, the count of root
                % segments did not grow, or it reports a parent, or the segment it started on was
                % split (its Points changed since just before this attempt, so only the point
                % form itself can have changed them), or the model gained two line handles (the
                % split piece and the branch; a loose line adds one), or it started exactly on a
                % drawn segment and one handle was added; for a fresh line, the source port
                % reports it.
                joined = false;
                after = find_system(wsys, 'SearchDepth', 1, 'FindAll', 'on', 'Type', 'line');
                if trunk == -1
                    joined = lineOf(srcH) ~= -1 && (n0 < 0 || trunkCount() <= expect);
                else
                    if n0 >= 0, joined = trunkCount() <= expect; end
                    if ~joined, try, joined = get_param(h, 'LineParent') ~= -1; catch, end, end
                    if ~joined && seg ~= -1
                        try, joined = ~isequal(get_param(seg, 'Points'), segPts0); catch, end
                    end
                    if ~joined, joined = numel(after) - numel(before) >= 2; end
                    % a start exactly on a drawn segment is always attached by the point form; at
                    % an existing junction that adds one handle and splits nothing
                    if ~joined && seg ~= -1 && offNow == 0, joined = numel(after) - numel(before) >= 1; end
                end
                ok = hp ~= -1 && h ~= -1 && joined && ~isLoose(h) && followsPoints(h, pts);
                if ~ok
                    % undo: the segment at the destination is a leaf, so deleting it takes nothing
                    % else; a line that never reached the destination is deleted by the handle
                    % add_line returned, but only if that handle is new (never a trunk that was
                    % there before, whose deletion would take the whole rail with it)
                    if h ~= -1
                        try, delete_line(h); catch, end
                    elseif hp ~= -1 && ~any(before == hp)
                        try, delete_line(hp); catch, end
                    end
                    how = 'router';
                end
            end
        end
        if strcmp(how, 'router')
            addByPorts(srcH, dstH, 'on');
            h = lineOf(dstH);
            routerList{end+1} = sprintf('%s: %s -> %s', wsys, portLabel(srcH), portLabel(dstH));   % the system too: the homes reuse block names
        end
        assert(lineOf(dstH) ~= -1 && lineOf(srcH) ~= -1, 'wire: the connection %s -> %s was not made', portLabel(srcH), portLabel(dstH));
        if strcmp(wsys, mdl)
            nWired.(strrep(how, ' ', '_')) = nWired.(strrep(how, ' ', '_')) + 1;
        else
            nWiredIn.(strrep(how, ' ', '_')) = nWiredIn.(strrep(how, ' ', '_')) + 1;
        end
        if opt.Verbose && ~strcmp(how, 'points')
            try, qd = mat2str(round(get_param(h, 'Points'))); catch, qd = '?'; end
            fprintf('\n      wire %s -> %s: %s (planned %s, drawn %s)', portLabel(srcH), portLabel(dstH), how, mat2str(round(pts)), qd);
        end
    end

    function n = trunkCount()
        % the number of root segments (lines that start at a port, not on another line) on the
        % root diagram, or -1 when this MATLAB cannot filter lines by SegmentType
        try
            n = numel(find_system(wsys, 'SearchDepth', 1, 'FindAll', 'on', 'Type', 'line', 'SegmentType', 'trunk'));
            if n == 0 && ~isempty(find_system(wsys, 'SearchDepth', 1, 'FindAll', 'on', 'Type', 'line')), n = -1; end
        catch
            n = -1;
        end
    end

    function tf = isLoose(h)
        % true when Simulink reports the line as not connected at both ends (a dangling end);
        % never true once that flag has been seen on a line known to be joined (see wire)
        tf = false;
        if looseFlagUnreliable, return; end
        try, tf = strcmp(get_param(h, 'Connected'), 'off'); catch, end
    end

    function h = addByPorts(srcH, dstH, routing)
        try
            h = add_line(wsys, srcH, dstH, 'autorouting', routing);
        catch
            h = add_line(wsys, dstH, srcH, 'autorouting', routing);
        end
    end

    function h = wireIn(sys, srcH, dstH, pts)
        % wire() inside a subsystem (a house block or a home): the same method, drawn in sys and
        % counted apart (stepSave reports the root and the insides separately)
        wsys = sys;
        try
            h = wire(srcH, dstH, pts);
        catch ME
            wsys = mdl;
            rethrow(ME);
        end
        wsys = mdl;
    end

    function h = lineOf(ph)
        % the line at a port, read through its block's LineHandles (the read proven on R2024b)
        blk = get_param(ph, 'Parent');
        P = get_param(blk, 'PortHandles'); Lh = get_param(blk, 'LineHandles');
        for f = fieldnames(P)'
            i = find(P.(f{1}) == ph, 1);
            if ~isempty(i), h = Lh.(f{1})(i); return; end
        end
        error('build_normal_model:port', 'handle %g is not a port of %s', ph, blk);
    end

    function [q, d, hs] = nearestTee(sys, pt, vert)
        % The point nearest to pt on a drawn wire that crosses the branch's first leg (a
        % horizontal segment when the leg is vertical, a vertical one when it is horizontal)
        % and spans pt along that leg; pt moves only along the leg. Also returns the distance
        % and the segment found (-1 and inf when there is none).
        q = pt; d = inf; hs = -1;
        lns = find_system(sys, 'SearchDepth', 1, 'FindAll', 'on', 'Type', 'line');
        for h = lns(:)'
            try, poly = get_param(h, 'Points'); catch, continue; end
            for i = 1:size(poly, 1) - 1
                a = poly(i, :); b = poly(i+1, :);
                if vert && a(2) == b(2) && min(a(1), b(1)) <= pt(1) && pt(1) <= max(a(1), b(1))
                    cp = [pt(1) a(2)];
                elseif ~vert && a(1) == b(1) && min(a(2), b(2)) <= pt(2) && pt(2) <= max(a(2), b(2))
                    cp = [a(1) pt(2)];
                else
                    continue;
                end
                dc = norm(cp - pt);
                if dc < d, d = dc; q = cp; hs = h; end
            end
        end
    end

    function ok = followsPoints(h, pts)
        % true when the drawn line runs through horizontal and vertical segments only, starts
        % and ends (within 3 px) where pts says, and has the same bends as pts, each within
        % 10 px (repeated and collinear points dropped on both sides). A line Simulink drew
        % its own way is horizontal-and-vertical too, so the ends alone would not tell; a bend
        % moved a few px is Simulink's own adjustment and passes, a leg left out or added does
        % not. A plan of one point (a link between touching ports) passes if the drawn line
        % stays within 3 px of it.
        try
            q = get_param(h, 'Points');
        catch
            ok = false; return;
        end
        q = dropCollinear(q); pts = dropCollinear(pts);
        if isempty(q), ok = false; return; end
        if size(pts, 1) == 1
            ok = all(max(abs(q - pts(1, :)), [], 2) <= 3);
            return;
        end
        if norm(q(1, :) - pts(1, :)) > norm(q(end, :) - pts(1, :)), q = flipud(q); end   % stored the other way round
        ok = size(q, 1) == size(pts, 1) ...
            && all(q(1:end-1, 1) == q(2:end, 1) | q(1:end-1, 2) == q(2:end, 2)) ...
            && max(abs(q(1, :) - pts(1, :))) <= 3 && max(abs(q(end, :) - pts(end, :))) <= 3 ...
            && max(abs(q(:) - pts(:))) <= 10;
    end

    function pl = dropCollinear(pl)
        % the polyline without repeated points and without points inside a straight run
        keep = true(size(pl, 1), 1);
        for i = 2:size(pl, 1)
            if all(pl(i, :) == pl(i-1, :)), keep(i) = false; end
        end
        pl = pl(keep, :);
        keep = true(size(pl, 1), 1);
        for i = 2:size(pl, 1) - 1
            a = pl(i, :) - pl(i-1, :); b = pl(i+1, :) - pl(i, :);
            if a(1) * b(2) - a(2) * b(1) == 0 && dot(a, b) > 0, keep(i) = false; end
        end
        pl = pl(keep, :);
    end

    function d = distToPolyline(poly, pt)
        % the distance from pt to the polyline poly (n-by-2)
        d = inf;
        for i = 1:size(poly, 1) - 1
            a = poly(i, :); b = poly(i+1, :); ab = b - a;
            if all(ab == 0), t = 0; else, t = max(0, min(1, dot(pt - a, ab) / dot(ab, ab))); end
            d = min(d, norm(pt - (a + t * ab)));
        end
        if size(poly, 1) == 1, d = norm(pt - poly(1, :)); end
    end

    function e = endNear(q, ph)
        % the end of the drawn polyline q that lies at the port ph (whichever end is nearer to
        % the port's reported Position; a physical line may be stored in either direction)
        try
            pp = get_param(ph, 'Position');
        catch
            e = q(end, :); return;
        end
        if norm(q(1, :) - pp) < norm(q(end, :) - pp), e = q(1, :); else, e = q(end, :); end
    end

    function pts = fitEnds(pts, pStart, pEnd)
        % move the planned ends onto pStart and pEnd (where Simulink attaches the line), keeping
        % the first and last legs horizontal or vertical; [] leaves that end alone
        if size(pts, 1) == 2 && ~isempty(pStart) && ~isempty(pEnd)
            % one leg only: it stays straight when both attach points share its coordinate;
            % otherwise the wire gets a jog halfway (moving both ends would tilt it)
            vert = pts(2, 1) == pts(1, 1);
            if (vert && pStart(1) == pEnd(1)) || (~vert && pStart(2) == pEnd(2))
                pts = [pStart; pEnd];
            elseif vert
                ym = round((pStart(2) + pEnd(2)) / 2);
                pts = [pStart; pStart(1) ym; pEnd(1) ym; pEnd];
            else
                xm = round((pStart(1) + pEnd(1)) / 2);
                pts = [pStart; xm pStart(2); xm pEnd(2); pEnd];
            end
            return;
        end
        n = size(pts, 1);
        if ~isempty(pStart)
            firstVert = pts(2, 1) == pts(1, 1);
            if all(pts(2, :) == pts(1, :)) && n >= 3, firstVert = pts(3, 1) ~= pts(2, 1); end   % zero-length: across the next leg
            if firstVert, pts(2, 1) = pStart(1); else, pts(2, 2) = pStart(2); end
            pts(1, :) = pStart;
        end
        if ~isempty(pEnd)
            lastVert = pts(n-1, 1) == pts(n, 1);
            if all(pts(n-1, :) == pts(n, :)) && n >= 3, lastVert = pts(n-2, 1) ~= pts(n-1, 1); end   % zero-length: across the previous leg
            if lastVert, pts(n-1, 1) = pEnd(1); else, pts(n-1, 2) = pEnd(2); end
            pts(n, :) = pEnd;
        end
        pts = dropCollinear(pts);
    end

    function s = portLabel(ph)
        try
            s = sprintf('%s:%s%d', get_param(get_param(ph, 'Parent'), 'Name'), get_param(ph, 'PortType'), get_param(ph, 'PortNumber'));
        catch
            s = sprintf('port %g', ph);
        end
    end

    function bad = slantedWires(sys)
        % every line of sys that has a segment which is neither horizontal nor vertical
        bad = {};
        lns = find_system(sys, 'SearchDepth', 1, 'FindAll', 'on', 'Type', 'line');
        for h = lns(:)'
            try, q = get_param(h, 'Points'); catch, continue; end
            if size(q, 1) >= 2 && ~all(q(1:end-1, 1) == q(2:end, 1) | q(1:end-1, 2) == q(2:end, 2))
                bad{end+1} = sprintf('from (%d,%d) to (%d,%d)', round(q(1,1)), round(q(1,2)), round(q(end,1)), round(q(end,2))); %#ok<AGROW>
            end
        end
    end

    function deleteWholeLine(lh, kind, idx)
        % delete the whole signal line (trunk and every branch) that the given port hangs on
        h = lh.(kind)(idx);
        if h == -1, return; end
        chain = lineChain(h);
        if ishandle(chain(end)), delete_line(chain(end)); end
    end

    function chain = lineChain(h)
        % h and its ancestors up to the top segment, by following LineParent; every handle is
        % taken once and the walk is capped, so it ends whatever the line reports
        chain = h;
        for it = 1:64
            try
                par = get_param(chain(end), 'LineParent');
            catch
                return;
            end
            if isempty(par) || par(1) == -1 || ~ishandle(par(1)) || any(chain == par(1)), return; end
            chain(end+1) = par(1); %#ok<AGROW>
        end
    end

    function deleteLinesOf(blk)
        lh = get_param(blk, 'LineHandles');
        fn = fieldnames(lh);
        for i = 1:numel(fn)
            hs = lh.(fn{i});
            for h = hs(:)'
                if h ~= -1 && ishandle(h), delete_line(h); end
            end
        end
    end

    function segs = lineSegments(h)
        % the segment h and everything below it, gathered without recursion: each handle is
        % taken once, so the walk ends even when a line reports a child it already listed
        segs = h;
        todo = h;
        while ~isempty(todo)
            cur = todo(1);
            todo(1) = [];
            try
                kids = get_param(cur, 'LineChildren');
            catch
                kids = [];
            end
            for k = reshape(kids, 1, [])
                if k ~= -1 && ishandle(k) && ~any(segs == k)
                    segs(end+1) = k; %#ok<AGROW>
                    todo(end+1) = k; %#ok<AGROW>
                end
            end
            assert(numel(segs) < 5000, 'the walk below line %g did not end', h);
        end
        segs = segs(:);
    end

    function dsts = lineDsts(h)
        % every destination port of the line h belongs to (a trunk may report several)
        dsts = [];
        for s = reshape(lineSegments(h), 1, [])
            dsts = [dsts; linePorts(s, 'DstPortHandle')]; %#ok<AGROW>
        end
        dsts = unique(dsts, 'stable');
    end

    function ps = linePorts(h, which)
        % the valid port handles a segment reports for 'SrcPortHandle' or 'DstPortHandle'
        try
            ps = get_param(h, which);
        catch
            ps = [];
        end
        ps = ps(:);
        ps = ps(ps ~= -1);
        ps = ps(ishandle(ps));
    end

    function k = portKind(p)
        % 1 for a signal port, 2 for a physical (LConn/RConn, PortType 'connection') or unknown port
        try
            pt = lower(get_param(p, 'PortType'));
        catch
            k = 2;
            return;
        end
        if any(strcmp(pt, {'inport', 'outport', 'enable', 'trigger', 'ifaction', 'reset', 'state'}))
            k = 1;
        else
            k = 2;
        end
    end

    function k = segmentKind(h)
        % 0 when the segment ends on no port, else the highest portKind of its ports
        k = 0;
        for pp = reshape([linePorts(h, 'SrcPortHandle'); linePorts(h, 'DstPortHandle')], 1, [])
            k = max(k, portKind(pp));
        end
    end

    function k = kindOf(hs)
        % the highest segmentKind over a list of segments
        k = 0;
        for h = reshape(hs, 1, [])
            if ishandle(h), k = max(k, segmentKind(h)); end
        end
    end

    function tf = hasLineChildren(h)
        try
            kids = get_param(h, 'LineChildren');
        catch
            kids = [];
        end
        kids = kids(:);
        tf = any(kids ~= -1 & kids ~= h & ishandle(kids));
    end

    function tf = isTopSegment(h)
        chain = lineChain(h);
        tf = numel(chain) == 1;
    end

    function [bad, why] = danglingSegments(sys)
        % Signal line segments of sys with a loose end, found without recursion. Only a segment
        % that itself reports a signal port is judged. A segment that reports a physical
        % (LConn/RConn) port, or no port at all, is left alone: Simulink stores the ports of a
        % connection line at either end of its branches and does not report the ports and the
        % parent/child links of those branches the way it does for signal lines (the first two
        % builds of this script lost wiring to walks over them), so the build steps check the
        % electrical wiring through LineHandles instead.
        bad = []; why = {};
        L = find_system(sys, 'FindAll', 'on', 'SearchDepth', 1, 'Type', 'line');
        for h = reshape(L, 1, [])
            if ~ishandle(h), continue; end
            if segmentKind(h) ~= 1, continue; end
            sp = linePorts(h, 'SrcPortHandle');
            dp = linePorts(h, 'DstPortHandle');
            if ~isempty(sp) && isempty(dp) && ~hasLineChildren(h)
                bad(end+1) = h; why{end+1} = 'signal line that ends nowhere'; %#ok<AGROW>
            elseif isempty(sp) && ~isempty(dp) && isTopSegment(h)
                bad(end+1) = h; why{end+1} = 'signal line without a source'; %#ok<AGROW>
            end
        end
    end

    function deleteDangling(sys)
        % remove every signal segment that lost one of its ends, until nothing changes
        for it = 1:30
            bad = danglingSegments(sys);
            if isempty(bad), return; end
            for h = bad
                if ishandle(h), delete_line(h); end
            end
        end
    end

    function noteLooseWires(sys)
        % A wire joined at one end only (the editor draws it red and dashed) is reported here,
        % never asserted: the electrical wiring is guaranteed by the LineHandles check in
        % stepRails, and this reading rests on Simulink's 'Connected' flag, which no build has
        % read for the branches of electrical lines yet (they report no parent and one port
        % each, so the other conditions do not keep them out). A line is listed when Simulink
        % reports it as not connected and it is a root segment with no branches that reports
        % exactly one port. When this MATLAB has no 'Connected' flag nothing is listed.
        loose = {};
        L = find_system(sys, 'FindAll', 'on', 'SearchDepth', 1, 'Type', 'line');
        for h = reshape(L, 1, [])
            if ~ishandle(h) || ~isLoose(h), continue; end
            try, par = get_param(h, 'LineParent'); top = isempty(par) || par(1) == -1; catch, top = true; end
            if ~top || hasLineChildren(h), continue; end
            np = numel(linePorts(h, 'SrcPortHandle')) + numel(linePorts(h, 'DstPortHandle'));
            if np ~= 1, continue; end
            try, pts = mat2str(round(get_param(h, 'Points'))); catch, pts = '?'; end
            loose{end+1} = pts; %#ok<AGROW>
        end
        if ~isempty(loose)
            fprintf('    note: in %s, %d wire(s) read as joined at one side only (Simulink reports them not connected): %s\n', ...
                sys, numel(loose), strjoin(loose, '; '));
        end
    end

    function assertNoDangling(sys)
        [bad, why] = danglingSegments(sys);
        if isempty(bad), return; end
        desc = cell(1, numel(bad));
        for i = 1:numel(bad)
            try
                pts = mat2str(get_param(bad(i), 'Points'));
            catch
                pts = '?';
            end
            desc{i} = sprintf('%s at %s', why{i}, pts);
        end
        error('build_normal_model:dangling', 'unconnected line ends left in %s: %s', sys, strjoin(desc, '; '));
    end

    function deleteBranchTo(sys, blk)
        % delete a sink block and the branch feeding it; re-attach the other destinations if the
        % deletion took the whole line with it
        lh = get_param(blk, 'LineHandles');
        h = lh.Inport(1);
        if h ~= -1
            chain = lineChain(h);
            trunk = chain(end);
            srcPort = get_param(trunk, 'SrcPortHandle');
            nm = get_param(trunk, 'Name');
            mine = get_param(blk, 'PortHandles');
            others = setdiff(lineDsts(trunk), mine.Inport(1));
            delete_line(h);
            for d = others(:)'
                if get_param(d, 'Line') == -1
                    h2 = add_line(sys, srcPort, d, 'autorouting', 'on');
                    if ~isempty(nm), set_param(h2, 'Name', nm); end
                end
            end
        end
        delete_block(blk);
    end

    function renameLine(sys, oldName, newName)
        h = find_system(sys, 'FindAll', 'on', 'SearchDepth', 1, 'Type', 'line', 'Name', oldName);
        if isempty(h)
            h = find_system(sys, 'FindAll', 'on', 'SearchDepth', 1, 'Type', 'line', 'Name', newName);
            assert(~isempty(h), 'no line named %s (or %s) inside %s', oldName, newName, sys);
            return
        end
        set_param(h(1), 'Name', newName);
    end

    function labelScope(blk, ttl)
        % the title and y label of a scope's one display: cosmetic, so never fatal
        try
            cfg = get_param(blk, 'ScopeConfiguration');
            cfg.ActiveDisplay = 1;
            cfg.Title = ttl;
            cfg.YLabel = 'V RMS';
        catch
        end
    end
    function deleteAnnotation(h)
        try
            a = get_param(h, 'Object'); a.delete;
        catch
            try, delete_block(h); catch, end
        end
    end

    function addLabel(txt, pos, fs, sys)
        % A text label on the root diagram, or in sys when given. The annotation is created under a placeholder
        % name and its text set afterwards: run 9 (2026-10-26) came out without its three
        % labels and the error was swallowed, most likely because
        % Simulink.Annotation('<model>/House 1') resolves that path to the block called
        % House 1. Cosmetic, so a failure is reported as a note instead of stopping the build.
        % Only the two creation calls and the Text assignment can throw; everything cosmetic
        % after them is guarded. Whatever was created but not finished is deleted by its own
        % handle, never looked up by name, so a finished label is never touched.
        if nargin < 4, sys = mdl; end
        tmp = sprintf('recap_label_%d_%d', round(pos(1)), round(pos(2)));
        ok = false; why = ''; a = []; h = [];
        try
            a = Simulink.Annotation(sys, tmp);
            a.Text = txt;
            try, a.Position = pos; catch, try, a.Position = pos(1:2); catch, end, end
            try, a.FontSize = fs; catch, end
            ok = true;
        catch e1
            why = e1.message;
            if ~isempty(a), try, a.delete; catch, end, end        % the placeholder, its text never set
            try                                                   % second way: the Note form
                h = add_block('built-in/Note', [sys '/' tmp], 'Position', pos);
                set_param(h, 'Name', txt);
                try, set_param(h, 'FontSize', num2str(fs)); catch, end
                ok = true;
            catch e2
                why = [why ' / ' e2.message];
                if ~isempty(h), deleteAnnotation(h); end          % a Note left with the placeholder name
            end
        end
        if ~ok
            fprintf('    note: the label "%s" could not be added in %s (%s); add it by hand\n', txt, sys, why);
        end
    end

    function ds = runWindow(t0, t1)
        % overrides apply to this run only; the saved model keeps the full-day settings.
        % OutputTimes must lie inside [StartTime, StopTime], so the output grid is narrowed too.
        in = Simulink.SimulationInput(mdl);
        in = in.setModelParameter('StartTime', num2str(t0), 'StopTime', num2str(t1), ...
                                  'OutputTimes', sprintf('%d:%d:%d', t0, prm.Ts_out, t1), ...
                                  'ReturnWorkspaceOutputs', 'on');
        simOut = sim(in);
        ds = simOut.sigsOut;
    end

% ================================================================== helpers
    function runStep(n, title, fcn)
        if opt.Verbose
            fprintf('[%02d] %-58s', n, title);
        end
        try
            fcn();
            if opt.Verbose
                fprintf(' ok\n');
            end
        catch ME
            if opt.Verbose
                fprintf(' FAILED\n');
            else
                fprintf('Stopped at step %02d: %s\n', n, title);
            end
            E = MException(sprintf('build_normal_model:step%02d', n), ...
                'Step %02d (%s) failed:\n%s', n, title, ME.message);
            throw(addCause(E, ME));      % keeps Simulink's own identifier and stack as the cause
        end
    end

    function mustExist(blk)
        try
            get_param(blk, 'Handle');
        catch
            error('expected block "%s" is not in the model (is this the EC.slx from the RECAP paper?)', blk);
        end
    end

    function b = blockByPattern(parent, pattern)
        b = find_system(parent, 'SearchDepth', 1, 'Regexp', 'on', 'Name', pattern);
        b = b(~strcmp(b, parent));
        assert(numel(b) == 1, 'expected exactly one block matching "%s" in %s, found %d', pattern, parent, numel(b));
        b = b{1};
    end

    function b = fromWithTag(parent, tag)
        b = find_system(parent, 'SearchDepth', 1, 'BlockType', 'From', 'GotoTag', tag);
        assert(numel(b) == 1, 'expected exactly one From block with tag %s in %s, found %d', tag, parent, numel(b));
        b = b{1};
    end

    function b = gotoWithTag(parent, tag)
        b = find_system(parent, 'SearchDepth', 1, 'BlockType', 'Goto', 'GotoTag', tag);
        assert(numel(b) == 1, 'expected exactly one Goto block with tag %s in %s, found %d', tag, parent, numel(b));
        b = b{1};
    end

    function deleteBlockAndLines(blk)
        deleteLinesOf(blk);
        delete_block(blk);
    end

    function deleteIfExists(blk)
        try
            get_param(blk, 'Handle');
        catch
            return
        end
        deleteBlockAndLines(blk);
    end

    function nameAndLog(lineH, name)
        set_param(lineH, 'Name', name);
        logLine(lineH);
    end

    function logLine(lineH)
        ph = get_param(lineH, 'SrcPortHandle');
        set_param(ph, 'DataLogging', 'on');
    end

    function y = sampleAt(ts, s)
        % value at time s; a step that lands on an output time can log two samples at one t,
        % so the later one is taken
        [tu, iu] = unique(ts.Time, 'last');
        y = interp1(tu, double(ts.Data(iu)), s);
    end

    function check(what, got, want, tol)
        if abs(got - want) > tol * max(abs(want), 1)
            error('%s = %.2f, expected %.2f (tolerance %.0f%%)', what, got, want, 100*tol);
        end
    end
end

% ================================================================== file lookup
function src = locateSource(given)
    if ~isempty(given)
        src = given;
        if exist(src, 'file') ~= 2 && exist(src, 'file') ~= 4
            error('build_normal_model:source', 'Source model not found: %s', src);
        end
        [d, n, e] = fileparts(src);
        if isempty(d), src = which([n e]); end
        if isempty(src), src = fullfile(pwd, given); end
        return
    end
    candidates = { fullfile(pwd, 'models', 'EC.slx'), ...
                   fullfile(pwd, 'EC.slx'), ...
                   which('EC.slx') };
    for i = 1:numel(candidates)
        if ~isempty(candidates{i}) && exist(candidates{i}, 'file')
            src = candidates{i};
            return
        end
    end
    error('build_normal_model:source', ...
        ['EC.slx not found. Copy EC/EC.slx from the supervisor''s MATLAB Drive into models/ ' ...
         '(or pass ''Source'',''path/to/EC.slx'').']);
end

% ================================================================== parameters
function prm = readParams()
% Local (not nested) function: its workspace is dynamic, so the parameter script may
% create variables here. microgrid_params.m must define one structure, prm, and nothing
% else: the blocks, the SOC mask, the solver settings and the checks all read its fields.
    microgrid_params;
    leftovers = setdiff(who, {'prm'});
    if ~exist('prm', 'var') || ~isstruct(prm) || ~isscalar(prm)
        error('build_normal_model:params', '%s must define one structure named prm (an old copy of microgrid_params.m?)', which('microgrid_params'));
    end
    if ~isempty(leftovers)
        error('build_normal_model:params', ...
            '%s must define only prm, not the loose variable(s) %s', which('microgrid_params'), strjoin(leftovers(:)', ', '));
    end
    names = {'T_end', 'Ts_out', 'G_peak', 'w_day', 'ph_day', 'T_amb', 'gamma_T', 'eta_inv', 'types', ...
             'Ppv_H2', 'Ppv_H3', 'dir_H2', 'dir_H3', 'AH_H2', 'AH_H3', 'AH_H4', 'soil_H2', 'soil_H3', 'skew', 'tilt_loss', ...
             'Ki_batt', 'I_batt_max', 'I_charge', 'SOC0', 'SOC_min', 'SOC_max', 'k_H1', 'k_H2', 'k_H3', 'k_H4', ...
             'n_H1', 'n_H2', 'n_H3', 'n_H4', 'R_drop', 'L_drop', 'spread', ...
             'S_tr', 'R_feeder', 'L_feeder', 'V_nom', 'd_H1', 'd_H2', 'd_H3', 'd_H4', 'w_H1', 'w_H2', 'w_H3', 'w_H4', ...
             'Prat_H2', 'Prat_H3', 'face_H2', 'face_H3', 'skw_H2', 'skw_H3', ...
             'Imax_H2', 'Imax_H3', 'Imax_H4', 'AHs_H2', 'AHs_H3', 'AHs_H4', 'Ichg_H2', 'Ichg_H3', 'Ichg_H4'};
    for i = 1:numel(names)
        if ~isfield(prm, names{i})
            error('build_normal_model:params', '%s does not define prm.%s', which('microgrid_params'), names{i});
        end
    end
    if ~(isscalar(prm.I_batt_max) && isfinite(prm.I_batt_max) && prm.I_batt_max > 0)
        error('build_normal_model:params', 'prm.I_batt_max must be a positive current in A RMS (it is %s)', mat2str(prm.I_batt_max));
    end
    if ~(prm.SOC_min >= 0 && prm.SOC_min < prm.SOC0 && prm.SOC0 < prm.SOC_max && prm.SOC_max <= 100)
        error('build_normal_model:params', 'need 0 <= SOC_min < SOC0 < SOC_max <= 100 (they are %g, %g, %g)', prm.SOC_min, prm.SOC0, prm.SOC_max);
    end
    if ~(abs(prm.skew) <= 1)
        error('build_normal_model:params', 'prm.skew must lie between -1 and 1, or an east or west panel would give negative power (it is %g)', prm.skew);
    end
    if ~(isscalar(prm.I_charge) && isfinite(prm.I_charge) && prm.I_charge >= 0 && prm.I_charge <= prm.I_batt_max)
        error('build_normal_model:params', 'prm.I_charge must lie between 0 and prm.I_batt_max, in A RMS (it is %s)', mat2str(prm.I_charge));
    end
    % the four home types (the defaults in microgrid_params.m, or the pop-up's community_types.mat):
    % four counts, four panel sizes and four battery sizes; the lists and counts below are made from them
    for f = {'n', 'Ppv', 'AH'}
        if ~isfield(prm.types, f{1}) || numel(prm.types.(f{1})) ~= 4 || any(~isfinite(prm.types.(f{1}))) || any(prm.types.(f{1}) < 0)
            error('build_normal_model:params', 'prm.types must hold n, Ppv and AH with four entries each, one per home type (run makeCommunity again)');
        end
    end
    if any(prm.types.n < 1 | prm.types.n ~= round(prm.types.n))
        error('build_normal_model:params', 'every home type needs a whole number of homes, 1 or more, because each type has its own house block (they are %s; run makeCommunity again)', mat2str(prm.types.n));
    end
    % every home of House 2 and House 3: one panel size, one direction and one battery size each
    for s = {'H2', 'H3'}
        n = prm.(['n_' s{1}]);
        for f = {'Ppv_', 'dir_', 'AH_'}
            v = prm.([f{1} s{1}]);
            if numel(v) ~= n || ~isvector(v) || any(~isfinite(v))
                error('build_normal_model:params', 'prm.%s%s must list one value per home: %d entries (it has %d)', f{1}, s{1}, n, numel(v));
            end
        end
        if any(prm.(['Ppv_' s{1}]) < 0) || any(prm.(['AH_' s{1}]) < 0)
            error('build_normal_model:params', 'prm.Ppv_%s and prm.AH_%s cannot be negative (0 means no panel or no battery)', s{1}, s{1});
        end
        if any(~ismember(prm.(['dir_' s{1}]), [-1 0 1]))
            error('build_normal_model:params', 'prm.dir_%s takes 0 (south), 1 (east) or -1 (west) for each home', s{1});
        end
    end
    % House 3 has no battery block and House 4 no panel block, so their lists say so
    if any(prm.AH_H3 > 0)
        error('build_normal_model:params', 'prm.AH_H3 must be all zeros: House 3 is the type with panels and no battery (a home with both belongs in House 2)');
    end
    if numel(prm.AH_H4) ~= prm.n_H4 || any(~isfinite(prm.AH_H4)) || any(prm.AH_H4 < 0)
        error('build_normal_model:params', 'prm.AH_H4 must list one battery size per home of House 4: %d entries (it has %d)', prm.n_H4, numel(prm.AH_H4));
    end
    % the homes: a whole number of them per group, one share and one cable length each, shares summing to 1
    for s = {'H1', 'H2', 'H3', 'H4'}
        n = prm.(['n_' s{1}]); w = prm.(['w_' s{1}]); d = prm.(['d_' s{1}]);
        if ~(isscalar(n) && isfinite(n) && n >= 1 && n == round(n))
            error('build_normal_model:params', 'prm.n_%s must be a whole number of homes, 1 or more (it is %s)', s{1}, mat2str(n));
        end
        if numel(w) ~= n || numel(d) ~= n
            error('build_normal_model:params', 'prm.w_%s and prm.d_%s must have prm.n_%s = %d entries (they have %d and %d)', ...
                s{1}, s{1}, s{1}, n, numel(w), numel(d));
        end
        if abs(sum(w) - 1) > 1e-9 || any(w <= 0)
            error('build_normal_model:params', 'prm.w_%s must be positive shares that sum to 1 (they sum to %.9f)', s{1}, sum(w));
        end
    end
end

