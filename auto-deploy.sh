#!/bin/bash

clear
echo "===================================="
echo "     AUTO DEVOPS DEPLOY SYSTEM"
echo "===================================="

# -------------------------------
# 1. INPUTS with security
# -------------------------------
read -p "Enter project name: " PROJECT_NAME
read -p "Enter project folder path: " PROJECT_PATH

# Security: Don't echo tokens
echo -n "Enter GitHub username: "
read GITHUB_USER

echo -n "Enter GitHub Personal Access Token: "
read -s GITHUB_TOKEN
echo

echo -n "Enter Netlify Token: "
read -s NETLIFY_AUTH
echo

# -------------------------------
# VALIDATION
# -------------------------------
if [ ! -d "$PROJECT_PATH" ]; then
  echo "❌ ERROR: Project folder not found!"
  exit 1
fi

# Check if directory has any files
if [ -z "$(ls -A "$PROJECT_PATH" 2>/dev/null)" ]; then
  echo "❌ ERROR: Project folder is empty!"
  exit 1
fi

if [ -z "$GITHUB_TOKEN" ]; then
  echo "❌ ERROR: GitHub token is empty!"
  exit 1
fi

if [ -z "$NETLIFY_AUTH" ]; then
  echo "❌ ERROR: Netlify token is empty!"
  exit 1
fi

echo "✔ Inputs OK"
echo "------------------------------------"

# -------------------------------
# SAFE & UNIQUE repo name
# -------------------------------
TIMESTAMP=$(date +%s)
SAFE_PROJECT_NAME="${PROJECT_NAME}-${TIMESTAMP}"

echo "🔧 Generated safe GitHub repo name: $SAFE_PROJECT_NAME"

# -------------------------------
# 2. CHECK IF REPO ALREADY EXISTS
# -------------------------------
echo "🔍 Checking if repository exists..."
CHECK_REPO=$(curl -s -u "$GITHUB_USER:$GITHUB_TOKEN" \
  "https://api.github.com/repos/$GITHUB_USER/$PROJECT_NAME" 2>/dev/null)

if echo "$CHECK_REPO" | grep -q "\"full_name\""; then
    echo "⚠ Repo '$PROJECT_NAME' already exists!"
    echo "Using unique repo name: $SAFE_PROJECT_NAME"
    FINAL_REPO_NAME="$SAFE_PROJECT_NAME"
else
    FINAL_REPO_NAME="$PROJECT_NAME"
fi

# -------------------------------
# 3. CREATE GITHUB REPO
# -------------------------------
echo "📦 Creating GitHub repository: $FINAL_REPO_NAME ..."
CREATE_REPO=$(curl -s -w "%{http_code}" -u "$GITHUB_USER:$GITHUB_TOKEN" \
     https://api.github.com/user/repos \
     -d "{\"name\":\"$FINAL_REPO_NAME\", \"private\": false}" 2>/dev/null)

HTTP_CODE=$(echo "$CREATE_REPO" | tail -n1)
RESPONSE_BODY=$(echo "$CREATE_REPO" | sed '$d')

if [ "$HTTP_CODE" = "201" ] || echo "$RESPONSE_BODY" | grep -q "created_at"; then
    echo "✔ GitHub repo created!"
else
    echo "❌ GitHub repo creation failed!"
    echo "Error: $RESPONSE_BODY"
    exit 1
fi

# -------------------------------
# 4. PUSH PROJECT TO GITHUB
# -------------------------------
echo "⬆ Uploading project to GitHub..."

cd "$PROJECT_PATH" || {
    echo "❌ ERROR: Cannot access project directory!"
    exit 1
}

# Check git configuration
if ! git config --global user.email >/dev/null 2>&1; then
    echo "⚠ Git email not configured. Setting defaults..."
    git config --global user.email "auto-deploy@example.com"
    git config --global user.name "Auto Deploy System"
fi

# Initialize git
echo "Initializing git repository..."
git init
if [ $? -ne 0 ]; then
    echo "❌ Git initialization failed!"
    exit 1
fi

# Remove existing origin if any
git remote remove origin 2>/dev/null

# Add origin with token
git remote add origin "https://$GITHUB_TOKEN@github.com/$GITHUB_USER/$FINAL_REPO_NAME.git"

# Add all files
echo "Adding files to git..."
git add .
if [ $? -ne 0 ]; then
    echo "❌ Git add failed!"
    exit 1
fi

# Commit
echo "Creating commit..."
git commit -m "Initial commit via Auto DevOps System" --no-verify
if [ $? -ne 0 ]; then
    echo "⚠ Warning: Commit might have issues, but continuing..."
fi

# Rename branch to main
git branch -M main 2>/dev/null

# Push to GitHub
echo "Pushing to GitHub..."
if git push -u origin main --force; then
    echo "✔ Code uploaded to GitHub!"
else
    echo "❌ ERROR: Failed to push to GitHub!"
    echo "Check your credentials and try again."
    exit 1
fi

# -------------------------------
# 5. CREATE NETLIFY SITE
# -------------------------------
RANDOM_ID=$(( RANDOM + 10000 ))
SITE_NAME="${FINAL_REPO_NAME}-${RANDOM_ID}"

echo "🌐 Creating Netlify site: $SITE_NAME ..."
CREATE_NETLIFY=$(curl -s -w "%{http_code}" -X POST \
  -H "Content-Type: application/json" \
  -H "Authorization: Bearer $NETLIFY_AUTH" \
  -d "{\"name\":\"$SITE_NAME\"}" \
  https://api.netlify.com/api/v1/sites 2>/dev/null)

HTTP_CODE=$(echo "$CREATE_NETLIFY" | tail -n1)
RESPONSE_BODY=$(echo "$CREATE_NETLIFY" | sed '$d')

SITE_ID=$(echo "$RESPONSE_BODY" | grep -o '"id":"[^"]*' | cut -d '"' -f4)

if [ -z "$SITE_ID" ]; then
    echo "❌ Netlify site creation failed!"
    echo "HTTP Code: $HTTP_CODE"
    echo "Response: $RESPONSE_BODY"
    exit 1
fi

echo "✔ Netlify site created! ID: $SITE_ID"

# -------------------------------
# 6. SELECT FOLDER TO DEPLOY
# -------------------------------
echo "📁 Select the folder to deploy (where index.html is)."
echo "Example: . (current folder), build, dist, public"
read -p "Enter folder name: " PUBLISH_DIR

# Handle current directory
if [ "$PUBLISH_DIR" = "." ]; then
    FULL_PATH="$PROJECT_PATH"
else
    # Remove leading/trailing slashes
    PUBLISH_DIR="${PUBLISH_DIR%/}"
    PUBLISH_DIR="${PUBLISH_DIR#/}"
    FULL_PATH="$PROJECT_PATH/$PUBLISH_DIR"
fi

if [ ! -d "$FULL_PATH" ]; then
    echo "❌ ERROR: Folder '$FULL_PATH' does not exist!"
    exit 1
fi

# Check if index.html exists
if [ ! -f "$FULL_PATH/index.html" ]; then
    echo "⚠ Warning: index.html not found in '$FULL_PATH'!"
    echo "Netlify may still work with other entry points."
    read -p "Continue anyway? (y/n): " CONTINUE
    if [[ ! "$CONTINUE" =~ ^[Yy]$ ]]; then
        echo "Deployment cancelled."
        exit 1
    fi
fi

# -------------------------------
# 7. ZIP & DEPLOY TO NETLIFY
# -------------------------------
echo "🚀 Zipping project contents..."
ZIP_FILE="/tmp/${FINAL_REPO_NAME}.zip"

# Create ZIP from the publish directory
cd "$FULL_PATH" || {
    echo "❌ ERROR: Cannot access publish directory!"
    exit 1
}

# Clean up old zip if exists
rm -f "$ZIP_FILE"

# Create zip
if zip -r "$ZIP_FILE" . -q; then
    echo "✔ ZIP created: $ZIP_FILE"
else
    echo "❌ Failed to create ZIP file!"
    exit 1
fi

# Verify zip was created
if [ ! -f "$ZIP_FILE" ]; then
    echo "❌ ZIP file was not created!"
    exit 1
fi

echo "🚀 Deploying to Netlify..."
DEPLOY_RESPONSE=$(curl -s -w "%{http_code}" -X POST \
  -H "Content-Type: application/zip" \
  -H "Authorization: Bearer $NETLIFY_AUTH" \
  --data-binary @"$ZIP_FILE" \
  "https://api.netlify.com/api/v1/sites/$SITE_ID/deploys" 2>/dev/null)

HTTP_CODE=$(echo "$DEPLOY_RESPONSE" | tail -n1)
RESPONSE_BODY=$(echo "$DEPLOY_RESPONSE" | sed '$d')

if [[ "$HTTP_CODE" = "200" || "$HTTP_CODE" = "201" ]] || [[ "$RESPONSE_BODY" == *"state"* ]]; then
    echo "✔ Deployment successful!"
    LIVE_URL="https://${SITE_NAME}.netlify.app"
    echo "===================================="
    echo "🎉 DEPLOYMENT COMPLETE"
    echo "🌍 Live URL: $LIVE_URL"
    echo "📊 GitHub Repo: https://github.com/$GITHUB_USER/$FINAL_REPO_NAME"
    echo "===================================="
    
    # Try to extract actual URL from response
    ACTUAL_URL=$(echo "$RESPONSE_BODY" | grep -o '"url":"[^"]*' | cut -d '"' -f4)
    if [ -n "$ACTUAL_URL" ]; then
        echo "🔗 Direct URL: $ACTUAL_URL"
    fi
else
    echo "❌ Deployment failed!"
    echo "HTTP Code: $HTTP_CODE"
    echo "Response: $RESPONSE_BODY"
    exit 1
fi

# Clean up
rm -f "$ZIP_FILE"
echo "🧹 Cleanup complete!"