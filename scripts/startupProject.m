function startupProject()
%STARTUPPROJECT  Runs automatically every time the project opens.
%
%   Loads the micro-grid parameters into the base workspace so the models
%   and the export scripts can use them, and prints a one-line summary of
%   which phase outputs exist. Registered with addStartupFile in
%   setupProject.

proj = currentProject;
root = proj.RootFolder;

% The load profile the original model needs (Phase 1 keeps it in PreLoadFcn
% as well, this just makes it available before any model is opened).
matFile = fullfile(root, 'data', 'raw', 'SmallScaleMicroGridSolarLoadData24h.mat');
if isfile(matFile)
    evalin('base', sprintf('load(''%s'')', matFile));
end

if exist('microgrid_params', 'file') == 2
    evalin('base', 'microgrid_params;');
end

fprintf('\nRECAP project open. ');
projectStatus('short');
end
