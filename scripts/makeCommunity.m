function makeCommunity(action)
%MAKECOMMUNITY  Ask how many homes of each type the energy community has, then build it.
%
%   makeCommunity            % pop-up: how many homes of each type; then build
%   makeCommunity('reset')   % back to the numbers written in microgrid_params.m (10, 20, 15, 5)
%
%   The four types of home, each in its own house block of the model:
%     Type 1  grid only                        -> House 1
%     Type 2  grid + solar panel + battery     -> House 2
%     Type 3  grid + solar panel, no battery   -> House 3
%     Type 4  grid + battery, no solar panel   -> House 4
%
%   The answer is saved in community_types.mat beside microgrid_params.m, which reads it,
%   so build_normal_model, exportNormalData and checkNormalData all see the same street.
%   The panel and battery sizes are not asked: they are prm.types.Ppv and prm.types.AH
%   in microgrid_params.m (4 kW and 100 Ah for type 2, 3 kW for type 3, 100 Ah for type 4).
%   A battery is run by the paper's controller: it holds its home's exchange with the grid
%   at zero while the controller is on (00:00-12:00 and 18:00-24:00) and stops at 20 % and
%   95 %. A type 2 battery is charged by its own panel. A type 4 battery has no panel, so
%   it charges from the grid between 12:00 and 18:00 (prm.I_charge in microgrid_params.m),
%   when the street's panels have power to spare.

arguments
    action (1,:) char = ''
end

cfg = fullfile(fileparts(which('microgrid_params')), 'community_types.mat');
if strcmpi(action, 'reset')
    if exist(cfg, 'file') == 2, delete(cfg); end
    fprintf('Back to the numbers in microgrid_params.m. Run build_normal_model to rebuild the model.\n');
    return
end

% Defaults: the last answer, or a 50-home street
n = [10 20 15 5];
if exist(cfg, 'file') == 2
    old = load(cfg);  n = old.n;
end
prompts = { ...
    'Type 1  -  grid only:  how many homes?'
    'Type 2  -  grid + solar panel + battery:  how many homes?'
    'Type 3  -  grid + solar panel, no battery:  how many homes?'
    'Type 4  -  grid + battery, no solar panel:  how many homes?'};
answer = {num2str(n(1)); num2str(n(2)); num2str(n(3)); num2str(n(4))};

while true
    answer = inputdlg(prompts, 'RECAP: build the energy community', [1 70], answer);
    if isempty(answer)
        fprintf('Cancelled: nothing changed.\n');
        return
    end
    v = str2double(answer);
    msg = problemWith(v);
    if isempty(msg), break; end
    uiwait(errordlg(msg, 'RECAP: please check the numbers', 'modal'));
end

n = round(v(1:4))';
if sum(n) > 60
    go = questdlg(sprintf(['%d homes: the build takes longer, and with this many homes on one ' ...
        'transformer the voltage may fall outside the 10 %% the check allows. Build anyway?'], sum(n)), ...
        'RECAP', 'Build anyway', 'Change the numbers', 'Change the numbers');
    if ~strcmp(go, 'Build anyway')
        fprintf('Nothing saved. Run makeCommunity again to change the numbers.\n');
        return
    end
end
save(cfg, 'n');

fprintf('\nEnergy community: %d homes\n', sum(n));
fprintf('  House 1  Type 1  grid only                      : %3d homes\n', n(1));
fprintf('  House 2  Type 2  solar panel + battery          : %3d homes\n', n(2));
fprintf('  House 3  Type 3  solar panel, no battery        : %3d homes\n', n(3));
fprintf('  House 4  Type 4  battery, no solar panel        : %3d homes\n\n', n(4));

go = questdlg('Build normal_model with these homes now? It takes a few minutes.', 'RECAP', ...
              'Build now', 'Later', 'Build now');
if strcmp(go, 'Build now')
    build_normal_model;
else
    fprintf(['Saved. Run build_normal_model before you simulate or export: the model must be ' ...
             'rebuilt for the new homes.\n']);
end
end

function msg = problemWith(v)
% Empty when the four answers can be built, otherwise one sentence saying what to fix.
msg = '';
cnt = v(1:4);
if any(isnan(v))
    msg = 'Every box needs a number.';
elseif any(cnt ~= round(cnt))
    msg = 'The numbers of homes must be whole numbers.';
elseif any(cnt < 1)
    msg = sprintf('The model needs at least one home of every type: each type has its own house block. Type %d has none.', find(cnt < 1, 1));
end
end
