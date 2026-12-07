function TONE_TX_MATLAB_12k()
% Continuous sine transmitter for transducer testing (Focusrite, 96 kHz).
% No intentional gaps between audio buffers. Requires audioDeviceWriter (Audio Toolbox).
%
% New in this version:
%   * OutMode 'bridge': L = +x, R = -x. Connect the transducer BETWEEN the two hot
%     conductors (L tip and R tip), NOT to ground -> voltage across it is doubled (+6 dB).
%     Works on the line outputs or the headphone output (headphone out usually drives a
%     ~50 ohm load better). Start with a low A, raise step by step, watch the level with
%     'l' / 'm' on the board: if the level stops rising or the tone distorts, the output
%     is overloaded -> go back one step.
%   * Fc may be a vector: step through the frequencies (Dwell s each) to find the
%     transducer peak with the 'm' monitor (tank: end-to-end peak near 32.5 kHz).
%   * Optional total duration (Duration = Inf: until Ctrl+C).
clc;
%% ---------------- Configuration ----------------
Fs       = 96000;
Fc       = 12000;          % Hz; scalar, or vector for a step test, e.g. 31000:250:35000
Dwell    = 3;              % s per frequency when Fc is a vector
A        = 0.9;           % peak amplitude (digital full scale = 1). 0.99 avoids clipping at +1
OutMode  = 'bridge';         % 'same'  : L = R = x  (one transducer on one output, as before)
                           % 'bridge': L = +x, R = -x (transducer between L and R hot, +6 dB)
                           % 'left' / 'right': one channel only, the other silent
Duration = Inf;            % s; Inf = until Ctrl+C
N        = 2048;           % samples per streaming buffer
Ramp_ms  = 20;             % fade-in at start (avoids a click / step into the transducer)

assert(all(Fc > 0 & Fc < Fs/2), 'Invalid carrier frequency');
assert(A > 0 && A <= 1, 'Amplitude must be within (0,1]');
assert(any(strcmpi(OutMode, {'same', 'bridge', 'left', 'right'})), 'OutMode: same | bridge | left | right');

%% ---------------- Select audio output ----------------
writer = [];
if ispc, drivers = {'ASIO', 'DirectSound'}; else, drivers = {'default'}; end
for d = 1:numel(drivers)
    try
        if ispc
            candidate = audioDeviceWriter('SampleRate', Fs, 'Driver', drivers{d});
        else
            candidate = audioDeviceWriter('SampleRate', Fs);
        end
        devices = string(getAudioDevices(candidate));
        fprintf('\nDriver: %s\n', drivers{d});  disp(devices);
        idx = find(contains(lower(devices), 'focusrite') | contains(lower(devices), 'scarlett'), 1);
        if ~isempty(idx)
            candidate.Device = char(devices(idx));
            writer = candidate;
            break;
        end
        release(candidate);
    catch ME
        fprintf('Driver %s unavailable: %s\n', drivers{d}, ME.message);
    end
end
if isempty(writer), error('Focusrite Scarlett not found. Check audio connection.'); end
cleanupObj = onCleanup(@() release(writer));

%% ---------------- Continuous NCO ----------------
n        = (0:N-1).';
phase    = 0;
nRamp    = round(Ramp_ms * 1e-3 * Fs);
sampTot  = 0;                        % samples written so far
fIdx     = 1;  sampInF = 0;          % step test: current frequency, samples spent on it
nDwell   = round(Dwell * Fs);
nTotal   = Duration * Fs;
totalUnderrun = 0;  frameCount = 0;

fprintf('\n====================================\n');
fprintf('CONTINUOUS TRANSDUCER TONE TEST\n');
fprintf('Fs       : %d Hz\n', Fs);
if isscalar(Fc)
    fprintf('Fc       : %.1f Hz\n', Fc);
else
    fprintf('Fc       : step %.0f..%.0f Hz, %d values, %.1f s each\n', Fc(1), Fc(end), numel(Fc), Dwell);
end
fprintf('Amplitude: %.3f (%.1f%% FS)\n', A, A * 100);
fprintf('OutMode  : %s\n', OutMode);
if strcmpi(OutMode, 'bridge')
    fprintf('  -> transducer between L hot and R hot, NO ground connection (+6 dB)\n');
end
fprintf('Device   : %s\n', writer.Device);
fprintf('Buffer   : %d samples\n', N);
fprintf('====================================\n');
fprintf('Press Ctrl+C to stop.\n\n');
if ~isscalar(Fc), fprintf('t = 0.0 s  ->  %.0f Hz\n', Fc(1)); end

%% ---------------- Real-time streaming ----------------
while sampTot < nTotal
    f     = Fc(fIdx);
    omega = 2 * pi * f / Fs;
    x = A * sin(phase + omega * n);

    if sampTot < nRamp                                   % fade-in
        g = min(1, (sampTot + n) / nRamp);
        x = x .* g;
    end

    switch lower(OutMode)
        case 'same',   out = [x  x];
        case 'bridge', out = [x -x];
        case 'left',   out = [x  zeros(N, 1)];
        case 'right',  out = [zeros(N, 1) x];
    end

    numUnderrun = writer(out);                           % blocks until the buffer can be written
    totalUnderrun = totalUnderrun + double(numUnderrun);
    frameCount = frameCount + 1;
    sampTot = sampTot + N;

    phase = mod(phase + omega * N, 2 * pi);             % continuous phase between buffers
                                                         % (also across frequency steps)
    if ~isscalar(Fc)
        sampInF = sampInF + N;
        if sampInF >= nDwell
            sampInF = 0;
            fIdx = fIdx + 1;
            if fIdx > numel(Fc), fIdx = 1; end           % restart the step sequence
            fprintf('t = %.1f s  ->  %.0f Hz\n', sampTot / Fs, Fc(fIdx));
        end
    end

    if mod(frameCount, 250) == 0
        fprintf('TX %.1f s | Underrun samples: %.0f\n', sampTot / Fs, totalUnderrun);
    end
end
fprintf('Done: %.1f s, underrun samples %.0f\n', sampTot / Fs, totalUnderrun);
end
