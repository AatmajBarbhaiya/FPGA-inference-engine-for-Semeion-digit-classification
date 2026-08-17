% Load the Semeion dataset (assumed to be in CSV format)
data = readmatrix('C:\IISC\Digital\Project\semeion.csv');  % Adjust the path if necessary

% Separate image data and labels
image_data = data(:, 1:256);  % The first 256 columns are image data
labels_data = data(:, 257:end);  % The last 10 columns are the labels (one-hot encoded)

% Open file for writing image data
fileID_images = fopen('images_data.txt', 'w');
% Loop through each image and write its data
for i = 1:size(image_data, 1)  % Iterate through each image (rows)
    % Write image data (1x256) as a binary string
    fprintf(fileID_images, '%s\n', num2str(image_data(i, :), '%d'));  % Binary representation
end
fclose(fileID_images);  % Close the file after writing

% Open file for writing labels data
fileID_labels = fopen('labels_data.txt', 'w');
% Loop through each label and write it
for i = 1:size(labels_data, 1)  % Iterate through each label (rows)
    % Write label data (1x10) as a binary string
    fprintf(fileID_labels, '%s\n', num2str(labels_data(i, :), '%d'));  % One-hot encoded labels
end
fclose(fileID_labels);  % Close the file after writing

disp('Data files generated: images_data.txt and labels_data.txt');
