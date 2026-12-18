%% RECAP micro-grid, Phase 1 parameters (NORMAL model)
% Every number the built model uses, in one structure named prm. Called from the
% normal_model.slx PreLoadFcn (after the .mat load) and by build_normal_model.m, so the
% base workspace holds the four profile arrays from the .mat and this one variable, and
% the blocks read the fields by name (prm.G_peak, prm.k_H2, prm.AH_H4, prm.n_H1, ...).

prm = struct();             % start clean: a field from an earlier session cannot survive

% --- Simulation ---
prm.T_end   = 24*60*60;     % s, one day (same as the original model)
prm.Ts_out  = 1;            % s, output grid used for the CSV export in Phase 2: one row per second (86 401 rows a day)

% --- Weather (one sky, shared by all the houses) ---
prm.G_peak  = 1000;         % W/m^2, clear-sky peak at solar noon
prm.w_day   = pi/(16*3600); % rad/s: a 16 h daylight arc, like the original solar data (04:00-20:00)
prm.ph_day  = -pi/4;        % sunrise 04:00, peak 12:00, sunset 20:00 (with the Saturation clip at 0)
prm.T_amb   = 25;           % degC, constant cell temperature (STC)

% --- The four types of home: how many of each, and how big their panels and batteries are ---
% The energy community has four types of home, and each type has its own house block:
%   Type 1  grid only                       -> House 1
%   Type 2  grid + solar panel + battery    -> House 2
%   Type 3  grid + solar panel, no battery  -> House 3
%   Type 4  grid + battery, no solar panel  -> House 4
% One entry per type, type 1 first. These are the numbers used when nobody has answered the
% pop-up; makeCommunity asks for the four counts in a pop-up and saves the answer in
% community_types.mat beside this file, and while that file exists it replaces the counts below.
% makeCommunity('reset') deletes the file again. The sizes are changed here, in this file.
prm.types.n   = [10 20 15 5];      % homes of type 1, 2, 3, 4 (at least one of each)
prm.types.Ppv = [0 4000 3000 0];   % W at STC, the panel of one home (types 2 and 3 have one)
prm.types.AH  = [0 100 0 100];     % Ah at 200 V, the battery of one home (types 2 and 4 have one; 100 Ah = 20 kWh)
if exist(fullfile(fileparts(mfilename('fullpath')), 'community_types.mat'), 'file') == 2
    prm.types.n = getfield(load(fullfile(fileparts(mfilename('fullpath')), 'community_types.mat')), 'n');   % the four counts from the pop-up
end

% --- How many homes each house block contains ---
% Every home is drawn inside its house block (double-click House 1 to see Home 1 .. Home 10).
prm.n_H1 = prm.types.n(1);  % homes of House 1: type 1, load only
prm.n_H2 = prm.types.n(2);  % homes of House 2: type 2, panel and battery
prm.n_H3 = prm.types.n(3);  % homes of House 3: type 3, panel only
prm.n_H4 = prm.types.n(4);  % homes of House 4: type 4, battery only

% --- Each home's own panel and battery, one entry per home, Home 1 first ---
% Made from the types above, so every home of a house is the same. They are lists so that a
% single home can still be changed by hand after these lines, for example
%   prm.Ppv_H2(3) = 6000;  prm.dir_H2(3) = 1;     % Home 3 of House 2: a 6 kW panel facing east
% Ppv = panel size in W at STC, dir = which way it faces (0 south, +1 east, -1 west),
% AH = battery size in Ah at 200 V (200 Ah = the paper's battery, 40 kWh).
% House 3 has no battery block and House 4 no panel block, so AH_H3 stays zero and there is no Ppv_H4.
prm.Ppv_H2 = repmat(prm.types.Ppv(2), 1, prm.n_H2);
prm.dir_H2 = zeros(1, prm.n_H2);
prm.AH_H2  = repmat(prm.types.AH(2), 1, prm.n_H2);
prm.Ppv_H3 = repmat(prm.types.Ppv(3), 1, prm.n_H3);
prm.dir_H3 = zeros(1, prm.n_H3);
prm.AH_H3  = zeros(1, prm.n_H3);
prm.AH_H4  = repmat(prm.types.AH(4), 1, prm.n_H4);

% --- PV arrays (one sky for everybody; the panel's size and direction make the difference) ---
prm.gamma_T = -0.004;       % 1/degC, power temperature coefficient
prm.soil_H2 = 0.95;         % roof / soiling factor of House 2's panels
prm.soil_H3 = 1.00;         % House 3's roofs are a little cleaner, which keeps the two groups distinguishable
prm.skew    = 0.5;          % how far an east or west panel shifts its output towards morning or afternoon
prm.tilt_loss = 0.10;       % an east or west panel gets 10 % less sun over the day than a south one
prm.eta_inv = 0.95;         % DC -> AC efficiency of every inverter (the original Scenario used 0.95)

% --- Home batteries (each home with one runs its own copy of the paper's controller law) ---
% The paper's controller integrates the power the home sends to the grid (gain Ki_batt) into a
% battery current, holds the home's exchange at zero from 00:00 to 12:00 and from 18:00 to 24:00,
% and clamps the current at 50 A RMS (10 kW at 200 V, more than any home here needs).
% The paper's SOC model has no limits; here a battery stops discharging at SOC_min and stops
% charging at SOC_max, so a battery that runs empty or full sends its home back to the grid.
% A type 2 battery is charged by its own panel in the morning. A type 4 battery has no panel:
% it charges from the grid at I_charge while the paper's controller is off, 12:00 to 18:00,
% which is when the street's panels have power to spare, and covers its home the rest of the day.
prm.Ki_batt    = 0.1;       % A per W per s, the paper's integral gain
prm.I_batt_max = 50;        % A RMS, the paper's controller limit, for every home battery
prm.I_charge   = 10;        % A RMS, midday charge of a battery with no panel (2 kW at 200 V; 0 = never charge)
prm.SOC0       = 80;        % %, every battery starts the day at 80 % (as in the paper)
prm.SOC_min    = 20;        % %, a battery never goes below this
prm.SOC_max    = 95;        % %, nor above this

% --- Load diversity (the original gives all the houses one identical profile) ---
prm.k_H1 = 1.00;
prm.k_H2 = 0.85;
prm.k_H3 = 1.15;            % one home of each group: 2500 W x k at the evening peak
prm.k_H4 = 0.95;

% --- Service cable from the group's connection point to each home (a series RL branch inside the home) ---
prm.R_drop = 0.02;          % ohm at the mean distance (about 20 m of 16 mm2 copper): 0.25 V at a 2.5 kW home
prm.L_drop = 2e-5;          % H at the mean distance
prm.spread = 0.10;          % the homes of a group differ by +/- 10 % in load and in cable length

% --- Service transformer and street feeder, sized for 50 homes ---
% The paper's 0.1 ohm sections were drawn for three houses; with 50 homes they would drop
% about 30 V at House 1 alone just before 18:00. 0.01 ohm per section (about 80 m of 240 mm2
% aluminium cable) keeps every group within the 10 % that EN 50160 allows all day.
prm.S_tr     = 200e3;       % VA, service transformer rating (was 75 kVA; the per-unit impedances stay the paper's)
prm.R_feeder = 0.01;        % ohm per line section (was 0.1); four sections, one per house
prm.L_feeder = 1e-5;        % H per line section (was 1e-4)
prm.V_nom    = 200;         % V RMS, nominal secondary voltage (two 100 V windings in series)

% --- Per-home weights and cable lengths (derived; nothing to tune here) ---
% Home i of a group gets the share w_Hx(i) of the group's load and a cable d_Hx(i) times the
% mean length: both run evenly from 1 - spread (Home 1, nearest and lightest) to 1 + spread
% (Home N, farthest and heaviest). The shares are divided by the count so they sum to 1: a
% group draws exactly n_Hx house-loads.
prm.d_H1 = 1 + prm.spread * linspace(-1, 1, prm.n_H1) * (prm.n_H1 > 1);
prm.d_H2 = 1 + prm.spread * linspace(-1, 1, prm.n_H2) * (prm.n_H2 > 1);
prm.d_H3 = 1 + prm.spread * linspace(-1, 1, prm.n_H3) * (prm.n_H3 > 1);
prm.d_H4 = 1 + prm.spread * linspace(-1, 1, prm.n_H4) * (prm.n_H4 > 1);
prm.w_H1 = prm.d_H1 / prm.n_H1;
prm.w_H2 = prm.d_H2 / prm.n_H2;
prm.w_H3 = prm.d_H3 / prm.n_H3;
prm.w_H4 = prm.d_H4 / prm.n_H4;

% Per-home panel and battery values the blocks use (derived; change the lists above instead)
prm.Prat_H2 = prm.Ppv_H2;                              % W, each inverter is sized to its own panel
prm.Prat_H3 = prm.Ppv_H3;
prm.face_H2 = 1 - prm.tilt_loss * abs(prm.dir_H2);     % share of the south panel's daily sun
prm.face_H3 = 1 - prm.tilt_loss * abs(prm.dir_H3);
prm.skw_H2  = prm.skew * prm.dir_H2;                   % + morning-heavy (east), - afternoon-heavy (west)
prm.skw_H3  = prm.skew * prm.dir_H3;
prm.Imax_H2 = prm.I_batt_max * (prm.AH_H2 > 0);       % A RMS, each home's battery current limit (0 = no battery)
prm.Imax_H3 = prm.I_batt_max * (prm.AH_H3 > 0);
prm.Imax_H4 = prm.I_batt_max * (prm.AH_H4 > 0);
prm.AHs_H2  = prm.AH_H2 + (prm.AH_H2 == 0);            % Ah, the SOC model's divisor (1 for a home with no battery, which never moves)
prm.AHs_H3  = prm.AH_H3 + (prm.AH_H3 == 0);
prm.AHs_H4  = prm.AH_H4 + (prm.AH_H4 == 0);
prm.Ichg_H2 = prm.I_charge * (prm.AH_H2 > 0 & prm.Ppv_H2 == 0);   % A RMS, midday charge: only a battery with no panel of its own
prm.Ichg_H3 = prm.I_charge * (prm.AH_H3 > 0 & prm.Ppv_H3 == 0);
prm.Ichg_H4 = prm.I_charge * (prm.AH_H4 > 0);
